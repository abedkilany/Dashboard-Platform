import 'dart:async';
import 'dart:io';

import 'package:dashboard_connector_sql_server/sql_server.dart';
import 'package:dashboard_connector_web_api/web_api.dart'
    show AuthorizeApiPolicyWrite;
import 'package:dashboard_permission_engine/permission_engine.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'dashboard_w02_app.dart';
import 'local_import_registration.dart';
import 'local_import_workspace.dart';
import 'native_local_import.dart';
import 'project_source_workspace.dart';
import 'project_visual_loader.dart';
import 'source_privacy_router.dart';
import 'sources/project_source_bundle.dart';
import 'sources/project_sql_server_session_pool.dart';
import 'sql_server_w02_composition.dart';

typedef RequestSqlServerTlsConsent =
    Future<SqlServerTlsExceptionConsent?> Function(
      ConnectionProfile profile,
      OperationContext context,
    );

typedef ResolveVisualResultsForSession = Future<List<QueryResultRef>?> Function(
  SqlServerW02Runtime runtime,
  SessionRef session,
  SourceGenerationStamp generation,
  VisualSpec spec,
  OperationContext context,
);

typedef ResolveTransformInputsForSession =
    Future<Map<String, List<QueryResultRef>>?> Function(
      SqlServerW02Runtime runtime,
      SessionRef session,
      SourceGenerationStamp generation,
      StoredTransformPipeline pipeline,
      OperationContext context,
    );

/// Starts the catalog or local imports using the host's authenticated identity
/// and its current project-scoped policies.
Future<void> startDashboardW02({
  required StoragePort storage,
  required ConnectionProfilePort profiles,
  required CredentialVaultPort vault,
  required AuthorizePrivacyPolicyWrite authorizePrivacyWrite,
  required AuthorizeApiPolicyWrite authorizeApiPolicyWrite,
  AuthorizeProjectPermissionPolicyWrite? authorizePermissionPolicyWrite,
  required AuthorizeVisualSpecAccess authorizeVisualAccess,
  RequestSqlServerTlsConsent? requestSqlServerTlsConsent,
  required String hostExecutablePath,
  required Directory appPrivateDataDirectory,
  required String? profileId,
  required OperationContext Function() newContext,
  Future<void> Function()? closeOwnedHostResources,
  LocalImportRegistration? localImport,
  VisualId? visualId,
  ResolveVisualResultsForSession? resolveVisualResults,
  ResolveTransformInputsForSession? resolveTransformInputs,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final context = newContext();
  context.checkActive();
  void checkCurrentContext() {
    context.checkActive();
    final current = newContext();
    current.checkActive();
    if (current.projectId != context.projectId ||
        current.principalId != context.principalId ||
        current.roleId != context.roleId ||
        !current.sourceScope.toSet().containsAll(context.sourceScope)) {
      throw StateError('Authenticated project context changed.');
    }
  }

  if ((visualId == null) != (resolveVisualResults == null)) {
    throw ArgumentError(
      'Visual ID and result resolver must be supplied together.',
    );
  }
  final importService = localImport == null
      ? null
      : localImport.bind(
          appPrivateDirectory: appPrivateDataDirectory,
          ownerContext: context,
          newContext: newContext,
        );
  SqlServerW02Runtime? sql;
  var importedResultRegistrationAvailable = false;
  final localWorkspace = importService == null
      ? null
      : LocalImportWorkspace(
          localImport: importService,
          newContext: () =>
              _singleSourceContext(newContext(), localImport!.sourceId),
          registerDataset: (datasetId, operation) async {
            final runtime = sql;
            if (runtime == null) {
              return const EngineResult.failure(
                EngineFailure(
                  code: 'query.imported_source_unavailable',
                  message: 'Current imported source query is unavailable.',
                ),
              );
            }
            return runtime.registerImportedDataset(datasetId, operation);
          },
          releaseRegisteredResult: (ref, operation) async {
            final runtime = sql;
            if (runtime != null) {
              await runtime.results.releaseResult(ref, operation);
            }
          },
          canRegisterDataset: () => importedResultRegistrationAvailable,
        );
  final profilePrivacy = ProjectSourcePrivacyAuthority(
    storage: storage,
    profiles: profiles,
    authorizeWrite: authorizePrivacyWrite,
  );
  final privacy = ProjectSourcePrivacyRouter(
    profiles: profilePrivacy,
    localImports: importService,
  );
  final localDatasetAuthority = importService == null
      ? null
      : NativeImportedDatasetAuthority(importService);
  final sourceBundle = ProjectSourceBundle.compose(
    storage: storage,
    profiles: profiles,
    vault: vault,
    privacy: privacy,
    authorizeRelationalSnapshot:
        (generation, credential, schema, table, projection, operation) async {
          if (!_exactSourceScope(generation, operation)) return false;
          final profile = await _currentProfile(
            profiles,
            generation,
            operation,
          );
          return profile != null &&
              profile.providerId != 'sql_server' &&
              profile.providerId != 'sqlite' &&
              profile.providerId != 'web_api' &&
              profile.credential?.id == credential.id &&
              credential.providerId == profile.providerId;
        },
    authorizeRelationalCatalog: (generation, schema, operation) async {
      if (!_exactSourceScope(generation, operation)) return false;
      final profile = await _currentProfile(profiles, generation, operation);
      return profile != null &&
          const {
            'postgresql',
            'mysql',
            'mariadb',
            'oracle',
          }.contains(profile.providerId) &&
          profile.credential?.id.isNotEmpty == true;
    },
    relationalHostExecutablePath: File(hostExecutablePath).absolute.uri
        .resolve('RelationalSnapshotHost.exe')
        .toFilePath(),
    authorizeApiPolicyWrite: authorizeApiPolicyWrite,
    authorizeApiCredential: (credential, generation, operation) async {
      if (!_exactSourceScope(generation, operation)) return false;
      final profile = await _currentProfile(profiles, generation, operation);
      if (profile == null ||
          profile.providerId != 'web_api' ||
          profile.credential?.id != credential.id ||
          credential.providerId != 'web_api') {
        return false;
      }
      SecretMaterial? material;
      try {
        material = await vault.read(credential, operation);
        operation.checkActive();
        return material != null;
      } on Object {
        return false;
      } finally {
        material?.dispose();
      }
    },
    authorizeSqliteSnapshot: (generation, table, projection, operation) async {
      if (!_exactSourceScope(generation, operation)) return false;
      final profile = await _currentProfile(profiles, generation, operation);
      return profile != null &&
          profile.providerId == 'sqlite' &&
          profile.credential == null &&
          (table == null || table.isNotEmpty) &&
          projection.every((column) => column.isNotEmpty);
    },
  );
  var handedOff = false;
  SecretMaterial? secret;
  SessionRef? session;
  ProjectSqlServerSessionPool? sqlPool;
  try {
    if (profileId == null) {
      if (context.projectId?.isNotEmpty != true ||
          context.principalId?.isNotEmpty != true ||
          context.roleId?.isNotEmpty != true) {
        throw StateError('Current project source context is unavailable.');
      }
      checkCurrentContext();
      runApp(
        _W02ResourceOwner(
          close: () async {
            try {
              await importService?.close();
            } finally {
              try {
                sourceBundle.close();
              } finally {
                await closeOwnedHostResources?.call();
              }
            }
          },
          child: MaterialApp(
            title: 'Dashboard',
            home: ProjectSourceWorkspace(
              registry: sourceBundle.registry,
              apiRoutes: sourceBundle.apiRoutes,
              newContext: newContext,
              localImport: localWorkspace,
            ),
          ),
        ),
      );
      handedOff = true;
      return;
    }

    final profile = await profiles.getById(profileId, context);
    checkCurrentContext();
    if (profile == null || profile.projectId != context.projectId) {
      throw StateError('Current connection profile is unavailable.');
    }
    if (profile.providerId != 'sql_server') {
      runApp(
        _W02ResourceOwner(
          close: () async {
            try {
              await importService?.close();
            } finally {
              try {
                sourceBundle.close();
              } finally {
                await closeOwnedHostResources?.call();
              }
            }
          },
          child: MaterialApp(
            title: 'Dashboard',
            home: ProjectSourceWorkspace(
              registry: sourceBundle.registry,
              apiRoutes: sourceBundle.apiRoutes,
              newContext: newContext,
              localImport: localWorkspace,
            ),
          ),
        ),
      );
      handedOff = true;
      return;
    }
    final runtime = sql = SqlServerW02Composition.composeProject(
      storage: storage,
      profiles: profiles,
      authorizePrivacyWrite: authorizePrivacyWrite,
      authorizePermissionPolicyWrite:
          authorizePermissionPolicyWrite ?? _denyPermissionPolicyWrite,
      authorizeVisualAccess: authorizeVisualAccess,
      hostExecutablePath: hostExecutablePath,
      appPrivateDataDirectory: appPrivateDataDirectory,
      sourceBundle: sourceBundle,
      projectPrivacyAuthority: privacy,
      importedDatasetAuthority: localDatasetAuthority,
      readImportedDataset: localDatasetAuthority?.readDataset,
      localPermissionAuthority: localDatasetAuthority,
    );
    importedResultRegistrationAvailable =
        runtime.importedDatasetExecution != null;
    if (requestSqlServerTlsConsent != null) {
      final consent = await requestSqlServerTlsConsent(profile, context);
      checkCurrentContext();
      if (consent != null &&
          !runtime.tlsConsentDecisions.approve(profile, consent, context)) {
        throw StateError('Certificate consent is unavailable.');
      }
    }
    final credential = profile.credential;
    if (credential != null) secret = await vault.read(credential, context);
    checkCurrentContext();
    final result = await runtime.connector.connect(profile, secret, context);
    if (result is! EngineSuccess<SessionRef>) {
      checkCurrentContext();
      throw StateError('SQL Server connection is unavailable.');
    }
    final ownedSession = session = result.value;
    checkCurrentContext();
    final generation = await runtime.sessions.generationForSession(
      ownedSession,
      context,
    );
    checkCurrentContext();
    if (generation == null ||
        generation.sourceId == null ||
        !context.sourceScope.contains(generation.sourceId)) {
      throw StateError('Current source generation is unavailable.');
    }
    sqlPool = ProjectSqlServerSessionPool(
      lifecycle: RuntimeProjectSqlServerSessionLifecycle(runtime),
      profiles: profiles,
      vault: vault,
      requestTlsConsent: requestSqlServerTlsConsent,
      initial: ProjectSqlServerBinding(
        profile: profile,
        principalId: context.principalId!,
        roleId: context.roleId,
        sourceId: generation.sourceId!,
        generation: generation,
        session: ownedSession,
      ),
    );
    checkCurrentContext();
    final loadVisual = visualId == null
        ? null
        : ProjectVisualLoader(
            visualId: visualId,
            resolveAuthorizedResults: (spec, context) => resolveVisualResults!(
              runtime,
              ownedSession,
              generation,
              spec,
              context,
            ),
          ).call;
    final transformResolver = resolveTransformInputs == null
        ? null
        : (StoredTransformPipeline pipeline, OperationContext context) =>
              resolveTransformInputs(
                runtime,
                ownedSession,
                generation,
                pipeline,
                context,
              );
    runApp(
      _W02ResourceOwner(
        close: () async {
          try {
            await sqlPool!.closeAll(newContext);
          } finally {
            try {
              await importService?.close();
            } finally {
              try {
                sourceBundle.close();
              } finally {
                await closeOwnedHostResources?.call();
              }
            }
          }
        },
        child: DashboardW02App(
          runtime: runtime,
          session: ownedSession,
          sourceBundle: runtime.sourceBundle,
          generation: generation,
          profileId: profileId,
          visualId: visualId,
          newContext: newContext,
          localImport: localWorkspace,
          loadVisual: loadVisual,
          resolveTransformInputs: transformResolver,
          sqlServerPool: sqlPool,
        ),
      ),
    );
    handedOff = true;
  } finally {
    secret?.dispose();
    if (!handedOff) {
      try {
        if (sqlPool != null) {
          await sqlPool.closeAll(newContext);
        } else if (session != null) {
          await _closeSql(sql!, session, newContext);
        }
      } finally {
        try {
          await importService?.close();
        } finally {
          try {
            sourceBundle.close();
          } finally {
            await closeOwnedHostResources?.call();
          }
        }
      }
    }
  }
}

Future<bool> _denyPermissionPolicyWrite({
  required String profileId,
  required SourceGenerationStamp generation,
  required RequiredScope scope,
  required OperationContext context,
}) async => false;

bool _exactSourceScope(
  SourceGenerationStamp generation,
  OperationContext context,
) =>
    generation.sourceId != null &&
    context.projectId == generation.projectId &&
    context.principalId?.isNotEmpty == true &&
    context.roleId?.isNotEmpty == true &&
    context.sourceScope.length == 1 &&
    context.sourceScope.single == generation.sourceId;

Future<ConnectionProfile?> _currentProfile(
  ConnectionProfilePort profiles,
  SourceGenerationStamp generation,
  OperationContext context,
) async {
  context.checkActive();
  if (!_exactSourceScope(generation, context)) return null;
  final profile = await profiles.getById(generation.profileId, context);
  context.checkActive();
  if (profile == null ||
      profile.id != generation.profileId ||
      profile.projectId != generation.projectId ||
      profile.incarnationId != generation.incarnationId ||
      profile.revision != generation.profileRevision) {
    return null;
  }
  return profile;
}

OperationContext _singleSourceContext(
  OperationContext context,
  String sourceId,
) {
  context.checkActive();
  if (sourceId.isEmpty || !context.sourceScope.contains(sourceId)) {
    throw StateError('Selected source is outside the authenticated scope.');
  }
  return OperationContext(
    correlationId: context.correlationId,
    requestId: context.requestId,
    cancellation: context.cancellation,
    deadline: context.deadline,
    projectId: context.projectId,
    principalId: context.principalId,
    roleId: context.roleId,
    sourceScope: <String>[sourceId],
    budget: context.budget,
    modelRevision: context.modelRevision,
  );
}

Future<void> _closeSql(
  SqlServerW02Runtime runtime,
  SessionRef session,
  OperationContext Function() newContext,
) async {
  try {
    final closed = await runtime.connector.close(session, newContext());
    if (closed is EngineSuccess<void>) return;
  } on Object {
    // Closing an owned host must still work after the app identity expired.
  }
  await runtime.sessions.discard(session.value);
}

final class _W02ResourceOwner extends StatefulWidget {
  const _W02ResourceOwner({required this.child, required this.close});

  final Widget child;
  final Future<void> Function() close;

  @override
  State<_W02ResourceOwner> createState() => _W02ResourceOwnerState();
}

final class _W02ResourceOwnerState extends State<_W02ResourceOwner>
    with WidgetsBindingObserver {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    unawaited(
      widget.close().catchError((Object _) {
        // Cleanup is best-effort if the host process has already detached.
      }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) _close();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
