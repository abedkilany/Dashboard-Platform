import 'dart:async';
import 'dart:io';

import 'package:dashboard_connector_sql_server/sql_server.dart';
import 'package:dashboard_connector_web_api/web_api.dart'
    show AuthorizeApiPolicyWrite;
import 'package:dashboard_permission_engine/permission_engine.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../features/transformation/m_editor/m_editor_session.dart';
import '../features/transformation/m_editor/m_editor_workspace.dart';
import 'dashboard_w02_app.dart';
import 'local_import_registration.dart';
import 'local_import_workspace.dart';
import 'native_local_import.dart';
import 'project_source_workspace.dart';
import 'project_transform_inputs.dart';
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
  ProjectTransformInputs? transformInputs;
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
          adoptRegisteredResult: (datasetId, result, operation) async =>
              await transformInputs?.adopt(datasetId, result, operation) ?? false,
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
  ProjectSqlServerSessionPool? sqlPool;
  Future<void> closeResources() async {
    try {
      await transformInputs?.close();
    } finally {
      try {
        await sqlPool?.closeAll(newContext);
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
  try {
    // Compose the project-owned result/query/transform services independent
    // of whether an initial SQL Server session has been selected. The SQL
    // connector opens its provider transport only on explicit connection.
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
    final inputs = transformInputs = ProjectTransformInputs(
      results: runtime.results,
      permissions: runtime.permissions,
    );
    importedResultRegistrationAvailable = runtime.importedDatasetExecution != null;
    final pool = sqlPool = ProjectSqlServerSessionPool(
      lifecycle: RuntimeProjectSqlServerSessionLifecycle(runtime),
      profiles: profiles,
      vault: vault,
      requestTlsConsent: requestSqlServerTlsConsent,
    );
    Widget openEditor() => MEditorWorkspace(
      session: MEditorSession(
        pipelines: runtime.transformPipelines,
        newContext: newContext,
        resolveProjectRevision: runtime.resolveProjectRevision,
        resolveCompiler: inputs.compiler,
      ),
      results: runtime.results,
      sourceAliases: inputs.aliases,
      resolveInputs: inputs.resolve,
      contextForPipeline: (pipeline) => inputs.operationFor(pipeline, newContext()),
    );

    Widget openSqlCatalog(ProjectSqlServerBinding binding, {bool embedded = true}) {
      final loadVisual = visualId == null
          ? null
          : ProjectVisualLoader(
              visualId: visualId,
              resolveAuthorizedResults: (spec, operation) => resolveVisualResults!(
                runtime, binding.session, binding.generation, spec, operation,
              ),
            ).call;
      return DashboardW02App(
        runtime: runtime,
        session: binding.session,
        sourceBundle: sourceBundle,
        generation: binding.generation,
        profileId: binding.profile.id,
        visualId: visualId,
        newContext: () => _singleSourceContext(newContext(), binding.sourceId),
        projectContext: newContext,
        localImport: localWorkspace,
        loadVisual: loadVisual,
        resolveTransformInputs: resolveTransformInputs == null
            ? inputs.resolve
            : (pipeline, operation) => resolveTransformInputs(
                runtime, binding.session, binding.generation, pipeline, operation,
              ),
        sqlServerPool: pool,
        openSqlCatalog: (binding) => openSqlCatalog(binding),
        openTransformEditor: openEditor,
        adoptTransformInput: inputs.adopt,
        embedded: embedded,
      );
    }

    Widget child = MaterialApp(
      title: 'Dashboard',
      home: ProjectSourceWorkspace(
        registry: sourceBundle.registry,
        apiRoutes: sourceBundle.apiRoutes,
        newContext: newContext,
        localImport: localWorkspace,
        sqlServerPool: pool,
        openSqlCatalog: (binding) => openSqlCatalog(binding),
        openTransformEditor: openEditor,
      ),
    );
    if (profileId != null) {
      final profile = await profiles.getById(profileId, context);
      checkCurrentContext();
      if (profile == null || profile.projectId != context.projectId) {
        throw StateError('Current connection profile is unavailable.');
      }
      if (profile.providerId == 'sql_server') {
        final binding = await pool.connect(profileId, context);
        checkCurrentContext();
        if (binding == null) {
          throw StateError('SQL Server connection is unavailable.');
        }
        child = openSqlCatalog(binding, embedded: false);
      }
    }
    checkCurrentContext();
    runApp(_W02ResourceOwner(close: closeResources, child: child));
    handedOff = true;
  } finally {
    if (!handedOff) await closeResources();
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
