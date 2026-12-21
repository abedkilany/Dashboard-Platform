import 'dart:io';

import 'package:dashboard_connection_engine/connection_engine.dart';
import 'package:dashboard_connector_sql_server/sql_server.dart'
    show sqlServerProviderId;
import 'package:dashboard_connector_web_api/web_api.dart'
    show AuthorizeApiPolicyWrite;
import 'package:dashboard_permission_engine/permission_engine.dart';
import 'package:dashboard_platform_foundation/platform_foundation.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_storage_engine/storage_engine.dart'
    show AuthorizeLocalDataset;
import 'package:dashboard_visualization_engine/visualization_engine.dart';

import 'host/durable_project_store.dart';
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
    required this.authorizeApiPolicyWrite,
    AuthorizeProjectPermissionPolicyWrite? this.authorizePermissionPolicyWrite,
    required this.authorizeVisualAccess,
    this.requestSqlServerTlsConsent,
    required this.newContext,
    required this.hostExecutablePath,
    required this.appPrivateDataDirectory,
    required this.profileId,
    this.localImport,
    this.visualId,
    this.resolveAuthorizedVisualResults,
    this.resolveTransformInputs,
    this.closeOwnedHostResources,
  }) : vault = _resolveVault(vault, credentialOwners, sourceInvalidator);

  final StoragePort storage;
  final ConnectionProfilePort profiles;
  final CredentialVaultPort vault;
  final AuthorizePrivacyPolicyWrite authorizePrivacyWrite;
  final AuthorizeApiPolicyWrite authorizeApiPolicyWrite;
  final AuthorizeProjectPermissionPolicyWrite? authorizePermissionPolicyWrite;
  final AuthorizeVisualSpecAccess authorizeVisualAccess;
  final RequestSqlServerTlsConsent? requestSqlServerTlsConsent;
  final OperationContext Function() newContext;
  final String hostExecutablePath;
  final Directory appPrivateDataDirectory;
  final String? profileId;
  final LocalImportRegistration? localImport;
  final VisualId? visualId;
  final ResolveVisualResultsForSession? resolveAuthorizedVisualResults;
  final ResolveTransformInputsForSession? resolveTransformInputs;
  final Future<void> Function()? closeOwnedHostResources;

  /// Opens durable metadata before constructing an authenticated app host.
  /// Identity and policy decisions still come from the caller's session bridge.
  static Future<AuthenticatedW02Host> openWithDurableProjectStore({
    required Directory appPrivateDataDirectory,
    required SourceInvalidationPort sourceInvalidator,
    required AuthorizePrivacyPolicyWrite authorizePrivacyWrite,
    required AuthorizeApiPolicyWrite authorizeApiPolicyWrite,
    required AuthorizeProjectPermissionPolicyWrite
    authorizePermissionPolicyWrite,
    required AuthorizeVisualSpecAccess authorizeVisualAccess,
    RequestSqlServerTlsConsent? requestSqlServerTlsConsent,
    required OperationContext Function() newContext,
    required String hostExecutablePath,
    required String? profileId,
    String? localImportSourceId,
    AuthorizeLocalDataset? authorizeLocalImport,
    VisualId? visualId,
    ResolveVisualResultsForSession? resolveAuthorizedVisualResults,
    ResolveTransformInputsForSession? resolveTransformInputs,
  }) async {
    final store = await DurableProjectStore.open(
      appPrivateDataDirectory: appPrivateDataDirectory,
    );
    try {
      final protectedStore = createSecureSecretStore();
      if ((localImportSourceId == null) != (authorizeLocalImport == null)) {
        throw ArgumentError(
          'A local source ID and authorizer must be supplied together.',
        );
      }
      return AuthenticatedW02Host(
        storage: store.storage,
        profiles: store.profiles,
        vault: CredentialVaultAdapter(
          store: protectedStore,
          providerId: sqlServerProviderId,
          ownerResolver: ConnectionProfileCredentialOwnerResolver(
            store.profiles,
          ),
          invalidator: sourceInvalidator,
        ),
        authorizePrivacyWrite: authorizePrivacyWrite,
        authorizeApiPolicyWrite: authorizeApiPolicyWrite,
        authorizePermissionPolicyWrite: authorizePermissionPolicyWrite,
        authorizeVisualAccess: authorizeVisualAccess,
        requestSqlServerTlsConsent: requestSqlServerTlsConsent,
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
        closeOwnedHostResources: store.close,
      );
    } on Object {
      await store.close();
      rethrow;
    }
  }

  /// Builds protected stores from the platform factory for SQL credentials
  /// and, when configured, the encrypted local import key.
  factory AuthenticatedW02Host.withPlatformServices({
    required StoragePort storage,
    required ConnectionProfilePort profiles,
    required SourceInvalidationPort sourceInvalidator,
    required AuthorizePrivacyPolicyWrite authorizePrivacyWrite,
    required AuthorizeApiPolicyWrite authorizeApiPolicyWrite,
    required AuthorizeProjectPermissionPolicyWrite
    authorizePermissionPolicyWrite,
    required AuthorizeVisualSpecAccess authorizeVisualAccess,
    RequestSqlServerTlsConsent? requestSqlServerTlsConsent,
    required OperationContext Function() newContext,
    required String hostExecutablePath,
    required Directory appPrivateDataDirectory,
    required String? profileId,
    String? localImportSourceId,
    AuthorizeLocalDataset? authorizeLocalImport,
    VisualId? visualId,
    ResolveVisualResultsForSession? resolveAuthorizedVisualResults,
    ResolveTransformInputsForSession? resolveTransformInputs,
    Future<void> Function()? closeOwnedHostResources,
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
        ownerResolver: ConnectionProfileCredentialOwnerResolver(profiles),
        invalidator: sourceInvalidator,
      ),
      authorizePrivacyWrite: authorizePrivacyWrite,
      authorizeApiPolicyWrite: authorizeApiPolicyWrite,
      authorizePermissionPolicyWrite: authorizePermissionPolicyWrite,
      authorizeVisualAccess: authorizeVisualAccess,
      requestSqlServerTlsConsent: requestSqlServerTlsConsent,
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
      closeOwnedHostResources: closeOwnedHostResources,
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
    var resourcesClosed = false;
    Future<void> closeResourcesOnce() async {
      if (resourcesClosed) return;
      resourcesClosed = true;
      await closeOwnedHostResources?.call();
    }

    try {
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
        authorizeApiPolicyWrite: _authorizeApiPolicyWrite,
        authorizePermissionPolicyWrite: _authorizePermissionPolicyWrite,
        authorizeVisualAccess: _authorizeVisualAccess,
        requestSqlServerTlsConsent: requestSqlServerTlsConsent,
        hostExecutablePath: hostExecutablePath,
        appPrivateDataDirectory: appPrivateDataDirectory,
        profileId: profileId,
        newContext: () => _captureContinuity(owner),
        localImport: localImport,
        visualId: visualId,
        resolveVisualResults: resolveAuthorizedVisualResults,
        resolveTransformInputs: resolveTransformInputs,
        closeOwnedHostResources: closeResourcesOnce,
      );
    } on Object {
      await closeResourcesOnce();
      rethrow;
    }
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

  Future<bool> _authorizeApiPolicyWrite(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    if (!_current(context) ||
        generation.projectId != context.projectId ||
        generation.sourceId == null ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != generation.sourceId) {
      return false;
    }
    try {
      final granted = await authorizeApiPolicyWrite(generation, context);
      return granted && _current(context);
    } on Object {
      return false;
    }
  }

  Future<bool> _authorizePermissionPolicyWrite({
    required String profileId,
    required SourceGenerationStamp generation,
    required RequiredScope scope,
    required OperationContext context,
  }) async {
    final authorizeWrite = authorizePermissionPolicyWrite;
    if (authorizeWrite == null ||
        !_current(context) ||
        generation.projectId != context.projectId ||
        generation.profileId != profileId ||
        generation.sourceId == null ||
        !context.sourceScope.contains(generation.sourceId)) {
      return false;
    }
    try {
      final granted = await authorizeWrite(
        profileId: profileId,
        generation: generation,
        scope: scope,
        context: context,
      );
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
