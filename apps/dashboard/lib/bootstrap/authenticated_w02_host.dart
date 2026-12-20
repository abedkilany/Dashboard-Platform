import 'dart:io';

import 'package:dashboard_connector_sql_server/sql_server.dart'
    show sqlServerProviderId;
import 'package:dashboard_platform_foundation/platform_foundation.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_storage_engine/storage_engine.dart'
    show AuthorizeLocalDataset;
import 'package:dashboard_visualization_engine/visualization_engine.dart';

import 'local_import_registration.dart';
import 'start_dashboard_w02.dart';

/// Production application entry for an already authenticated project session.
///
/// The host supplies durable project/profile/vault adapters and live policy
/// decisions from its authenticated session. Every operation receives a fresh
/// context from [newContext]; missing identity or a changed principal, role, or
/// project fails closed before the application is handed to Flutter.
final class AuthenticatedW02Host {
  AuthenticatedW02Host({
    required this.storage,
    required this.profiles,
    CredentialVaultPort? vault,
    CredentialOwnerResolver? credentialOwners,
    SourceInvalidationPort? sourceInvalidator,
    required this.authorizePrivacyWrite,
    required this.authorizeVisualAccess,
    required this.newContext,
    required this.hostExecutablePath,
    required this.appPrivateDataDirectory,
    required this.profileId,
    this.localImport,
    this.visualId,
    this.resolveAuthorizedVisualResults,
    this.resolveTransformInputs,
  }) : vault = _resolveVault(vault, credentialOwners, sourceInvalidator);

  final StoragePort storage;
  final ConnectionProfilePort profiles;
  final CredentialVaultPort vault;
  final AuthorizePrivacyPolicyWrite authorizePrivacyWrite;
  final AuthorizeVisualSpecAccess authorizeVisualAccess;
  final OperationContext Function() newContext;
  final String hostExecutablePath;
  final Directory appPrivateDataDirectory;
  final String? profileId;
  final LocalImportRegistration? localImport;
  final VisualId? visualId;
  final ResolveVisualResultsForSession? resolveAuthorizedVisualResults;
  final ResolveTransformInputsForSession? resolveTransformInputs;

  /// Builds protected stores from the platform factory for SQL credentials
  /// and, when configured, the encrypted local import key.
  factory AuthenticatedW02Host.withPlatformServices({
    required StoragePort storage,
    required ConnectionProfilePort profiles,
    required CredentialOwnerResolver credentialOwners,
    required SourceInvalidationPort sourceInvalidator,
    required AuthorizePrivacyPolicyWrite authorizePrivacyWrite,
    required AuthorizeVisualSpecAccess authorizeVisualAccess,
    required OperationContext Function() newContext,
    required String hostExecutablePath,
    required Directory appPrivateDataDirectory,
    required String? profileId,
    String? localImportSourceId,
    AuthorizeLocalDataset? authorizeLocalImport,
    VisualId? visualId,
    ResolveVisualResultsForSession? resolveAuthorizedVisualResults,
    ResolveTransformInputsForSession? resolveTransformInputs,
  }) {
    final protectedStore = createSecureSecretStore();
    if ((localImportSourceId == null) != (authorizeLocalImport == null)) {
      throw ArgumentError(
        'A local source ID and authorizer must be supplied together.',
      );
    }
    return AuthenticatedW02Host(
      storage: storage,
      profiles: profiles,
      vault: CredentialVaultAdapter(
        store: protectedStore,
        providerId: sqlServerProviderId,
        ownerResolver: credentialOwners,
        invalidator: sourceInvalidator,
      ),
      authorizePrivacyWrite: authorizePrivacyWrite,
      authorizeVisualAccess: authorizeVisualAccess,
      newContext: newContext,
      hostExecutablePath: hostExecutablePath,
      appPrivateDataDirectory: appPrivateDataDirectory,
      profileId: profileId,
      localImport: localImportSourceId == null
          ? null
          : LocalImportRegistration(
              sourceId: localImportSourceId,
              authorize: authorizeLocalImport!,
              protectedKeyStore: protectedStore,
            ),
      visualId: visualId,
      resolveAuthorizedVisualResults: resolveAuthorizedVisualResults,
      resolveTransformInputs: resolveTransformInputs,
    );
  }

  static CredentialVaultPort _resolveVault(
    CredentialVaultPort? supplied,
    CredentialOwnerResolver? owners,
    SourceInvalidationPort? invalidator,
  ) {
    if (supplied != null) return supplied;
    if (owners == null || invalidator == null) {
      throw ArgumentError(
        'A secure credential vault needs project owner and invalidation services.',
      );
    }
    return CredentialVaultAdapter(
      store: createSecureSecretStore(),
      providerId: sqlServerProviderId,
      ownerResolver: owners,
      invalidator: invalidator,
    );
  }

  /// Starts the W02 app after validating a current authenticated identity.
  Future<void> start() async {
    if ((visualId == null) != (resolveAuthorizedVisualResults == null)) {
      throw StateError(
        'Visual ID and authorized result resolver must be paired.',
      );
    }
    final owner = captureContext();
    await startDashboardW02(
      storage: storage,
      profiles: profiles,
      vault: vault,
      authorizePrivacyWrite: _authorizePrivacyWrite,
      authorizeVisualAccess: _authorizeVisualAccess,
      hostExecutablePath: hostExecutablePath,
      appPrivateDataDirectory: appPrivateDataDirectory,
      profileId: profileId,
      newContext: () => _captureContinuity(owner),
      localImport: localImport,
      visualId: visualId,
      resolveVisualResults: resolveAuthorizedVisualResults,
      resolveTransformInputs: resolveTransformInputs,
    );
  }

  /// Captures the authenticated identity and rejects incomplete host sessions.
  OperationContext captureContext() {
    final context = newContext();
    context.checkActive();
    if (!_validId(context.projectId) ||
        !_validId(context.principalId) ||
        !_validId(context.roleId) ||
        context.sourceScope.any((source) => !_validId(source))) {
      throw StateError('Authenticated project context is unavailable.');
    }
    return context;
  }

  OperationContext _captureContinuity(OperationContext owner) {
    final current = captureContext();
    if (current.projectId != owner.projectId ||
        current.principalId != owner.principalId ||
        current.roleId != owner.roleId ||
        !current.sourceScope.toSet().containsAll(owner.sourceScope)) {
      throw StateError('Authenticated project context changed.');
    }
    return current;
  }

  Future<bool> _authorizePrivacyWrite(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    if (!_current(context) ||
        generation.projectId != context.projectId ||
        generation.sourceId == null ||
        !context.sourceScope.contains(generation.sourceId)) {
      return false;
    }
    try {
      final granted = await authorizePrivacyWrite(generation, context);
      return granted && _current(context);
    } on Object {
      return false;
    }
  }

  Future<bool> _authorizeVisualAccess({
    required String operation,
    required String visualId,
    required OperationContext context,
  }) async {
    if (!_current(context) ||
        operation != 'read' && operation != 'write' && operation != 'delete' ||
        visualId.isEmpty ||
        visualId.length > 4096 ||
        visualId.contains('\u0000')) {
      return false;
    }
    try {
      final granted = await authorizeVisualAccess(
        operation: operation,
        visualId: visualId,
        context: context,
      );
      return granted && _current(context);
    } on Object {
      return false;
    }
  }

  bool _current(OperationContext context) {
    try {
      final current = _captureContinuity(context);
      return current.projectId == context.projectId &&
          current.principalId == context.principalId &&
          current.roleId == context.roleId &&
          current.sourceScope.toSet().containsAll(context.sourceScope);
    } on Object {
      return false;
    }
  }

  bool _validId(String? value) =>
      value != null &&
      value.isNotEmpty &&
      value.length <= 4096 &&
      !value.contains('\u0000');
}
