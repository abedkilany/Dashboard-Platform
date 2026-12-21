import 'dart:io';

import 'package:dashboard_cache_engine/cache_engine.dart';
import 'package:dashboard_connection_engine/src/modes/query_mode_policy.dart'
    show QueryModePolicy;
import 'package:dashboard_connector_sql_server/sql_server.dart';
import 'package:dashboard_discovery_engine/discovery_engine.dart';
import 'package:dashboard_permission_engine/permission_engine.dart';
import 'package:dashboard_query_engine/query_engine.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_transformation_engine/transformation_engine.dart';
import 'package:dashboard_visualization_engine/visualization_engine.dart';

import 'project_permission_router.dart';
import 'scoped_registered_query_cache.dart';
import 'sources/project_source_bundle.dart';

/// Application composition for the available SQL Server, catalog and D03
/// query paths. All authorization callbacks are backed by caller supplied
/// project stores and policy authorities; missing authorities fail closed.
final class SqlServerW02Composition {
  const SqlServerW02Composition._();

  /// Composes project-backed authorities without granting implicit access.
  /// Write and visual permissions are supplied by the authenticated app policy.
  static SqlServerW02Runtime composeProject({
    required StoragePort storage,
    required ConnectionProfilePort profiles,
    required AuthorizePrivacyPolicyWrite authorizePrivacyWrite,
    AuthorizeProjectPermissionPolicyWrite? authorizePermissionPolicyWrite,
    required AuthorizeVisualSpecAccess authorizeVisualAccess,
    required String hostExecutablePath,
    required Directory appPrivateDataDirectory,
    required ProjectSourceBundle sourceBundle,
    SourcePrivacyAuthority? projectPrivacyAuthority,
    ImportedDatasetAuthorityPort? importedDatasetAuthority,
    ReadRegisteredImportedDataset? readImportedDataset,
    LocalPermissionAuthorizationPort? localPermissionAuthority,
  }) {
    final privacy =
        projectPrivacyAuthority ??
        ProjectSourcePrivacyAuthority(
          storage: storage,
          profiles: profiles,
          authorizeWrite: authorizePrivacyWrite,
        );
    final plans = ProjectQueryPlanAuthorizer(storage);
    final visuals = ProjectVisualSpecStore(
      storage: storage,
      authorize: authorizeVisualAccess,
    );
    final permissionPolicies = PermissionPolicyRepository(storage, profiles);
    return compose(
      profiles: profiles,
      permissionPolicies: permissionPolicies,
      permissionProvisioner: AuthorizedPermissionPolicyProvisioner(
        repository: permissionPolicies,
        authorizeWrite:
            authorizePermissionPolicyWrite ?? _denyPermissionPolicyWrite,
      ),
      privacyAuthority: privacy,
      authorizeQueryPlan: plans.authorize,
      transformPipelines: ProjectTransformPipelineRepository(storage: storage),
      visualSpecs: visuals,
      hostExecutablePath: hostExecutablePath,
      appPrivateDataDirectory: appPrivateDataDirectory,
      sourceBundle: sourceBundle,
      projectStorage: storage,
      importedDatasetAuthority: importedDatasetAuthority,
      readImportedDataset: readImportedDataset,
      localPermissionAuthority: localPermissionAuthority,
    );
  }

  static SqlServerW02Runtime compose({
    required ConnectionProfilePort profiles,
    required PermissionPolicyRepository permissionPolicies,
    required AuthorizedPermissionPolicyProvisioner permissionProvisioner,
    required SourcePrivacyAuthority privacyAuthority,
    required AuthorizeTrustedQueryPlan authorizeQueryPlan,
    required MSourcePipelineRepositoryPort transformPipelines,
    required ProjectVisualSpecStore visualSpecs,
    required String hostExecutablePath,
    required Directory appPrivateDataDirectory,
    required ProjectSourceBundle sourceBundle,
    StoragePort? projectStorage,
    ImportedDatasetAuthorityPort? importedDatasetAuthority,
    ReadRegisteredImportedDataset? readImportedDataset,
    LocalPermissionAuthorizationPort? localPermissionAuthority,
  }) {
    final generationGuard = SqlServerProfileGenerationGuard(profiles);
    final sessions = SqlServerSessionRegistry(generationGuard: generationGuard);
    final tlsConsentDecisions = OneAttemptSqlServerTlsConsentSource();
    final tlsConsentAudit = FileSqlServerTlsConsentAuditSink(
      privateDirectory: appPrivateDataDirectory,
    );
    final tlsConsent = SqlServerTlsConsentAuthority(
      decisions: tlsConsentDecisions,
      audit: tlsConsentAudit,
    );
    final hostFactory = FixedWindowsSqlServerHostFactory(
      executablePath: hostExecutablePath,
    );

    late final ProviderExecuteFrameBinder frameBinder;
    final connector = SqlServerConnectionClient(
      generationGuard: generationGuard,
      sessions: sessions,
      hostFactory: hostFactory,
      tlsCertificateConsent: tlsConsent,
      resolveExecuteFrame: (session, plan, page, context) =>
          frameBinder.resolveFrame(session, plan, page, context),
    );

    Future<SourceGenerationStamp?> readSessionGeneration(
      SessionRef session,
      OperationContext context,
    ) => sessions.generationForSession(session, context);

    late final TrustedQueryPlanRegistry queryPlans;
    late final RegisteredCatalogPreviews previews;
    late final RegisteredQueryResults results;
    late final RegisteredQualityReports qualityReports;
    late final ScopedQueryCache cache;
    final sessionInvalidation = CallbackPermissionSessionInvalidator((
      event,
      context,
    ) async {
      if (!await sessions.invalidateSession(event.session, context)) {
        throw StateError('SQL Server session invalidation did not complete.');
      }
    });
    final permissionInvalidation = CompositePermissionStateInvalidator(
      sessions: sessionInvalidation,
      results: _W02PermissionResultInvalidation(
        queryPlans: () => queryPlans,
        previews: () => previews,
        results: () => results,
        qualityReports: () => qualityReports,
      ),
      caches: _W02PermissionCacheInvalidation(() => cache),
    );
    final providerPermissions = PermissionAuthorizationAdapter(
      connector: connector,
      profiles: profiles,
      policies: permissionPolicies,
      generationForSession: readSessionGeneration,
      identityForSession: (session, context) async {
        final identity = await sessions.identityForSession(session, context);
        final principalId = context.principalId;
        if (identity == null || principalId == null || principalId.isEmpty) {
          return null;
        }
        return PermissionSessionIdentity(
          principalId: principalId,
          roleId: context.roleId,
        );
      },
      invalidator: permissionInvalidation,
    );
    final PermissionAuthorizationPort permissions =
        localPermissionAuthority == null
        ? providerPermissions
        : ProjectPermissionAuthorizationRouter(
            profiles: providerPermissions,
            localImports: localPermissionAuthority,
          );
    final permissionReports = PermissionPortAdapter(
      connector: connector,
      profiles: profiles,
      policies: permissionPolicies,
      generationForSession: readSessionGeneration,
      invalidator: permissionInvalidation,
    );

    Future<EngineResult<PermissionReport>> readPermissionReport(
      SessionRef session,
      SecurityResource resource,
      OperationContext context,
    ) async {
      try {
        final generation = await readSessionGeneration(session, context);
        if (generation != null &&
            context.sourceScope.contains(generation.sourceId)) {
          final policy = await permissionPolicies.read(
            profileId: generation.profileId,
            resource: resource,
            context: context,
          );
          if (policy != null && policy.generation == generation) {
            return await permissionReports.evaluate(
              session,
              policy.scope,
              context,
            );
          }
        }
      } on Object {
        // Access to diagnostics fails closed when current authority is absent.
      }
      return const EngineResult<PermissionReport>.failure(
        EngineFailure(
          code: 'permission.audit_unavailable',
          message: 'The current permission report is unavailable.',
        ),
      );
    }

    final catalogAccess = CatalogAccessGuard(
      profiles: profiles,
      authorization: permissions,
      readSessionGeneration: readSessionGeneration,
    );
    final currentSchema = CatalogCurrentSchemaResolver(
      access: catalogAccess,
      readPage: ({
        required profileId,
        required generation,
        required session,
        required databaseId,
        required page,
        required context,
      }) => connector.schema(session, databaseId, page, context),
    );
    final authorityResolver = CurrentQueryAuthorityResolver(
      resolveGeneration: (session, context) async {
        final generation = await readSessionGeneration(session, context);
        if (generation == null) {
          return const EngineResult<SourceGenerationStamp>.failure(
            EngineFailure(
              code: 'query.current_generation_unavailable',
              message: 'Current SQL Server session authority is unavailable.',
            ),
          );
        }
        return EngineResult<SourceGenerationStamp>.success(generation);
      },
      resolveSchema: (session, generation, databaseId, tableIds, context) =>
          currentSchema.resolve(
            session,
            generation,
            databaseId,
            tableIds,
            context,
          ),
      authorization: permissions,
      resolvePrivacy: (generation, context) async {
        final stamp = await privacyAuthority.resolveCurrent(
          generation,
          context,
        );
        if (stamp == null) {
          return const EngineResult<SourcePrivacyStamp>.failure(
            EngineFailure(
              code: 'query.current_privacy_unavailable',
              message: 'Current source privacy authority is unavailable.',
            ),
          );
        }
        return EngineResult<SourcePrivacyStamp>.success(stamp);
      },
    );

    final transformations = StructuredTransformationEngine.withDefaultHandlers(
      foldPlan: foldTransformPlan,
    );
    final transformationAdapter = ErrorAwareTransformationAdapter(
      engine: transformations,
    );
    final transformPipelineResolver =
        RepositoryCurrentTransformPipelineResolver(
          repository: transformPipelines,
        );
    final materializationPolicy = SourcePrivacyPolicy(privacyAuthority);
    final derivedEvaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: transformPipelineResolver,
      transformation: transformationAdapter,
      resolveOutputColumns: transformationAdapter.resolveOutputColumns,
      compositeModePolicy: const QueryModePolicy(),
      permissionAuthorization: permissions,
      sourcePrivacyPolicy: materializationPolicy,
      authorizeMaterialization: (schemas, context) =>
          _authorizeDerivedMaterialization(
            schemas,
            context,
            materializationPolicy,
          ),
    );

    cache = ScopedQueryCache(
      authorization: permissions,
      resolveCurrentAuthority: (scope, context) async {
        final operation = scope.mode == 'import'
            ? ReadPermissionOperations.importRead
            : ReadPermissionOperations.queryRead;
        final current = await authorityResolver.authorizeAndResolve(
          session: scope.session,
          generation: scope.generation,
          databaseId: scope.databaseId,
          tableIds: scope.requiredTableIds.toList(growable: false),
          scopes: <RequiredScope>[
            RequiredScope(
              schemaVersion: 1,
              resource: SecurityResource(
                kind: ReadPermissionOperations.sourceResource,
                id: scope.sourceId,
              ),
              operations: const <String>[ReadPermissionOperations.catalogRead],
            ),
            RequiredScope(
              schemaVersion: 1,
              resource: SecurityResource(
                kind: ReadPermissionOperations.databaseResource,
                id: scope.databaseId,
              ),
              operations: const <String>[ReadPermissionOperations.catalogRead],
            ),
            for (final tableId in scope.requiredTableIds)
              RequiredScope(
                schemaVersion: 1,
                resource: SecurityResource(
                  kind: ReadPermissionOperations.tableResource,
                  id: tableId,
                ),
                operations: <String>[operation],
              ),
          ],
          context: context,
        );
        if (current is! EngineSuccess<CurrentQueryAuthority>) {
          return const EngineResult<CurrentQueryCacheAuthority>.failure(
            EngineFailure(
              code: 'cache.current_authority_unavailable',
              message: 'Current SQL Server cache authority is unavailable.',
            ),
          );
        }
        final value = current.value;
        return EngineResult<CurrentQueryCacheAuthority>.success(
          CurrentQueryCacheAuthority(
            session: value.session,
            generation: value.generation,
            databaseId: value.schema.databaseId,
            schemaRevision: value.schema.revision,
            schemaFingerprint: value.schema.fingerprint,
            privacy: value.privacy,
          ),
        );
      },
    );

    queryPlans = TrustedQueryPlanRegistry(authorize: authorizeQueryPlan);
    previews = RegisteredCatalogPreviews(authorityResolver: authorityResolver);
    frameBinder = ProviderExecuteFrameBinder(
      resolveBinding: (plan, context) => previews.containsPlan(plan)
          ? previews.resolveProviderBinding(plan, context)
          : queryPlans.resolveExecutionBinding(
              authorized: plan,
              authorityResolver: authorityResolver,
              context: context,
            ),
    );
    final queryExecution = RegisteredQueryExecution(
      planRegistry: queryPlans,
      authorityResolver: authorityResolver,
      resolveFrame: frameBinder.resolveFrame,
      executeProviderPage: (session, plan, page, context) =>
          connector.execute(session, plan, context, page: page),
      cache: SqlServerRegisteredQueryExecutionCache(cache),
      invalidateCache: ({required binding, required context}) async {
        context.checkActive();
        final generation = binding.generation;
        final sourceId = generation.sourceId;
        if (sourceId == null ||
            context.projectId != generation.projectId ||
            context.sourceScope.length != 1 ||
            context.sourceScope.single != sourceId ||
            binding.authority.generation != generation ||
            binding.authority.session.value != binding.session.value) {
          throw StateError(
            'Current registered query cache scope is unavailable.',
          );
        }
        // The scoped cache only exposes source-profile invalidation. This
        // clears every cached plan for the exact source profile before a
        // refresh reaches the provider; it cannot touch another source.
        cache.invalidateProfile(generation.projectId, generation.profileId);
        context.checkActive();
      },
    );
    final previewExecution = RegisteredCatalogPreviewExecution(
      previews: previews,
      resolveFrame: frameBinder.resolveFrame,
      executeProviderPage: (session, plan, page, context) =>
          connector.execute(session, plan, context, page: page),
    );
    results = RegisteredQueryResults(
      reauthorize: (page, context) =>
          page.transformPlanIdentity != null && page.parentResults.isNotEmpty
          ? _authorizeDerivedMaterialization(
              page.schemas,
              context,
              materializationPolicy,
            )
          : Future.value(_derivedMaterializationDenied),
      execution: queryExecution,
      catalogPreviews: previews,
      previewExecution: previewExecution,
      derivedEvaluator: derivedEvaluator,
      importedDatasetAuthority: importedDatasetAuthority,
    );
    if ((importedDatasetAuthority == null) != (readImportedDataset == null)) {
      throw ArgumentError(
        'Imported dataset authority and reader must be bound together.',
      );
    }
    final importedDatasetExecution = importedDatasetAuthority == null
        ? null
        : RegisteredImportedDatasetExecution(
            authority: importedDatasetAuthority,
            readDataset: readImportedDataset!,
          );
    qualityReports = RegisteredQualityReports(
      results: results,
      transformation: transformationAdapter,
      pipelineResolver: transformPipelineResolver,
      pipelineEvaluator: transformationAdapter,
      resolveOutputColumns: transformationAdapter.resolveOutputColumns,
      authorizeMaterialization: (schemas, context) =>
          _authorizeDerivedMaterialization(
            schemas,
            context,
            materializationPolicy,
          ),
    );
    final visuals = RegisteredVisualRegistry(
      resultsPort: results,
      currentSpecResolver: visualSpecs.resolve,
      resolveAncestor: results.resolveAuthorizedAncestor,
    );
    final transformFolding = TransformPlanFoldingAdapter(
      engine: transformations,
    );
    final previewAuthorizer = CatalogPreviewPlanAuthorizer(
      authorityResolver: authorityResolver,
      issuePreview: previews.issueCatalogPreview,
    );
    final catalogDiscovery = CatalogDiscoveryService(
      connector: connector,
      access: catalogAccess,
    );
    final catalogPreview = CatalogPreviewService(
      resolveCurrentSchema: currentSchema.resolve,
      access: catalogAccess,
      authorizeCatalogPreview: previewAuthorizer.authorizeCatalogPreview,
      queryResults: results,
    );

    return SqlServerW02Runtime._(
      connector: connector,
      sessions: sessions,
      permissions: permissions,
      privacyAuthority: privacyAuthority,
      permissionProvisioner: permissionProvisioner,
      readPermissionReport: readPermissionReport,
      permissionInvalidation: permissionInvalidation,
      cache: cache,
      tlsConsentDecisions: tlsConsentDecisions,
      tlsConsent: tlsConsent,
      queryPlans: queryPlans,
      previews: previews,
      authorityResolver: authorityResolver,
      currentSchema: currentSchema,
      queryExecution: queryExecution,
      previewExecution: previewExecution,
      results: results,
      catalogDiscovery: catalogDiscovery,
      previewAuthorizer: previewAuthorizer,
      catalogPreview: catalogPreview,
      transformations: transformations,
      transformFolding: transformFolding,
      transformPipelines: transformPipelines,
      visuals: visuals,
      visualSpecs: visualSpecs,
      qualityReports: qualityReports,
      sourceBundle: sourceBundle,
      projectStorage: projectStorage,
      importedDatasetExecution: importedDatasetExecution,
    );
  }
}

Future<bool> _denyPermissionPolicyWrite({
  required String profileId,
  required SourceGenerationStamp generation,
  required RequiredScope scope,
  required OperationContext context,
}) async => false;

const _derivedMaterializationDenied = EngineResult<void>.failure(
  EngineFailure(
    code: 'result.derived_materialization_denied',
    message: 'Current derived result privacy authority is unavailable.',
  ),
);

Future<EngineResult<void>> _authorizeDerivedMaterialization(
  List<ResultSchemaProvenance> schemas,
  OperationContext context,
  SourcePrivacyPolicy privacy,
) async {
  final stamps = <String, SourcePrivacyStamp>{};
  for (final schema in schemas) {
    final stamp = schema.privacy;
    final source = stamp.generation.sourceId;
    if (source == null) return _derivedMaterializationDenied;
    final previous = stamps.putIfAbsent(source, () => stamp);
    if (stamp.generation != previous.generation ||
        stamp.label != previous.label ||
        stamp.policyRevision != previous.policyRevision ||
        stamp.labelRevision != previous.labelRevision ||
        stamp.purposeId != previous.purposeId ||
        stamp.audienceId != previous.audienceId ||
        stamp.evidenceId != previous.evidenceId)
      return _derivedMaterializationDenied;
  }
  try {
    await privacy.authorizeMaterialization(
      stamps.values.toList(growable: false),
      context,
    );
    return const EngineResult<void>.success(null);
  } on SourcePrivacyPolicyException {
    return _derivedMaterializationDenied;
  }
}

final class SqlServerW02Runtime {
  const SqlServerW02Runtime._({
    required this.connector,
    required this.sessions,
    required this.permissions,
    required this.privacyAuthority,
    required this.permissionProvisioner,
    required this.readPermissionReport,
    required this.permissionInvalidation,
    required this.cache,
    required this.tlsConsentDecisions,
    required this.tlsConsent,
    required this.queryPlans,
    required this.previews,
    required this.authorityResolver,
    required this.currentSchema,
    required this.queryExecution,
    required this.previewExecution,
    required this.results,
    required this.catalogDiscovery,
    required this.previewAuthorizer,
    required this.catalogPreview,
    required this.transformations,
    required this.transformFolding,
    required this.transformPipelines,
    required this.visuals,
    required this.visualSpecs,
    required this.qualityReports,
    required this.sourceBundle,
    required this.projectStorage,
    required this.importedDatasetExecution,
  });

  final SqlServerConnectionClient connector;
  final SqlServerSessionRegistry sessions;
  final PermissionAuthorizationPort permissions;
  final SourcePrivacyAuthority privacyAuthority;
  final AuthorizedPermissionPolicyProvisioner permissionProvisioner;
  final Future<EngineResult<PermissionReport>> Function(
    SessionRef session,
    SecurityResource resource,
    OperationContext context,
  )
  readPermissionReport;
  final PermissionStateInvalidator permissionInvalidation;
  final ScopedQueryCache cache;
  final OneAttemptSqlServerTlsConsentSource tlsConsentDecisions;
  final SqlServerTlsConsentAuthority tlsConsent;
  final TrustedQueryPlanRegistry queryPlans;
  final RegisteredCatalogPreviews previews;
  final CurrentQueryAuthorityResolver authorityResolver;
  final CatalogCurrentSchemaResolver currentSchema;
  final RegisteredQueryExecution queryExecution;
  final RegisteredCatalogPreviewExecution previewExecution;
  final RegisteredQueryResults results;
  final CatalogDiscoveryService catalogDiscovery;
  final CatalogPreviewPlanAuthorizer previewAuthorizer;
  final CatalogPreviewService catalogPreview;
  final StructuredTransformationEngine transformations;
  final TransformPlanFoldingAdapter transformFolding;
  final MSourcePipelineRepositoryPort transformPipelines;
  final RegisteredVisualRegistry visuals;
  final ProjectVisualSpecStore visualSpecs;
  final RegisteredQualityReports qualityReports;

  /// Additional project-scoped source adapters owned by the authenticated
  /// host. The SQL Server runtime remains its existing independent route.
  final ProjectSourceBundle sourceBundle;
  final StoragePort? projectStorage;
  final RegisteredImportedDatasetExecution? importedDatasetExecution;

  Future<EngineResult<QueryResultRef>> registerImportedDataset(
    String datasetId,
    OperationContext context,
  ) async {
    context.checkActive();
    final importer = importedDatasetExecution;
    if (importer == null) {
      return const EngineResult.failure(
        EngineFailure(
          code: 'query.imported_source_unavailable',
          message: 'Current imported source query is unavailable.',
        ),
      );
    }
    return importer.execute(
      datasetId: datasetId,
      context: context,
      registerPage: results.registerCurrentImportedPage,
    );
  }

  /// Returns the current persisted project revision for optimistic M-source
  /// saves. Model revision is not a substitute for this storage CAS value.
  Future<int?> resolveProjectRevision(OperationContext context) async {
    context.checkActive();
    final storage = projectStorage;
    final projectId = context.projectId;
    if (storage == null || projectId == null || projectId.isEmpty) return null;
    final project = await storage.readProject(projectId, context);
    context.checkActive();
    if (project == null ||
        project.id != projectId ||
        project.schemaVersion != 1 ||
        project.revision < 0) {
      return null;
    }
    return project.revision;
  }

  /// Builds an M compiler only from an authorized current schema snapshot.
  /// Duplicate names are kept in table-scoped maps so the parser/compiler can
  /// distinguish same-named columns in separate selected source tables.
  Future<MSourceCompiler?> resolveMSourceCompiler({
    required SessionRef session,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required List<TableId> tableIds,
    required OperationContext context,
  }) async {
    if (tableIds.isEmpty ||
        tableIds.length > 64 ||
        tableIds.toSet().length != tableIds.length) {
      return null;
    }
    final orderedTableIds = List<TableId>.of(tableIds)..sort();
    final resolved = await currentSchema.resolve(
      session,
      generation,
      databaseId,
      orderedTableIds,
      context,
    );
    context.checkActive();
    if (resolved is! EngineSuccess<SchemaSnapshot> ||
        resolved.value.sourceId != generation.sourceId ||
        resolved.value.databaseId != databaseId ||
        resolved.value.schemaVersion != 2 ||
        resolved.value.visibility != SchemaVisibility.authorizedSubset) {
      return null;
    }
    final byTable = <String, Map<String, ColumnId>>{};
    final typesByTable = <String, Map<String, String>>{};
    final tableInputIds = <String, String>{};
    final tablesById = <TableId, SchemaTable>{
      for (final table in resolved.value.tables) table.id: table,
    };
    if (tablesById.length != orderedTableIds.length) return null;
    for (var index = 0; index < orderedTableIds.length; index++) {
      final tableId = orderedTableIds[index];
      final table = tablesById[tableId];
      final alias = index == 0 ? 'Source' : 'Source${index + 1}';
      if (table == null ||
          table.id.isEmpty ||
          table.id.length > 256 ||
          table.id.contains('\u0000')) {
        return null;
      }
      final columns = <String, ColumnId>{};
      final types = <String, String>{};
      for (final column in table.columns) {
        if (column.physicalName.isEmpty ||
            column.id.isEmpty ||
            columns.containsKey(column.physicalName)) {
          return null;
        }
        columns[column.physicalName] = column.id;
        types[column.physicalName] = column.logicalType;
      }
      if (columns.isEmpty) return null;
      byTable[alias] = columns;
      typesByTable[alias] = types;
      tableInputIds[alias] = table.id;
    }
    if (byTable.length != orderedTableIds.length) return null;
    return MSourceCompiler(
      columnIdsByName: byTable.values.first,
      logicalTypesByName: typesByTable.values.first,
      sourceColumnIdsByName: byTable,
      sourceLogicalTypesByName: typesByTable,
      sourceIdsByName: tableInputIds,
    );
  }

  /// Production DirectQuery refresh entry point. It preserves registered-plan
  /// authorization while forcing cache invalidation and provider I/O.
  Stream<EngineResult<QueryResultRef>> refreshRegisteredQuery(
    AuthorizedPlan plan,
    OperationContext context,
    RegisterCurrentQueryPage registerPage, {
    RevokeCurrentQueryPage? revokePage,
  }) => queryExecution.execute(
    plan,
    context,
    registerPage,
    revokePage: revokePage,
    forceRefresh: true,
  );

  SingleTableQueryAuthorizer get queryAuthorizer => SingleTableQueryAuthorizer(
    registry: queryPlans,
    authorityResolver: authorityResolver,
  );
}

final class _W02PermissionResultInvalidation
    implements PermissionResultInvalidationPort {
  const _W02PermissionResultInvalidation({
    required this.queryPlans,
    required this.previews,
    required this.results,
    required this.qualityReports,
  });

  final TrustedQueryPlanRegistry Function() queryPlans;
  final RegisteredCatalogPreviews Function() previews;
  final RegisteredQueryResults Function() results;
  final RegisteredQualityReports Function() qualityReports;

  @override
  Future<void> discardResults(
    PermissionInvalidationEvent event,
    OperationContext context,
  ) async {
    context.checkActive();
    final generation = event.previousGeneration;
    if (context.projectId != generation.projectId ||
        generation.sourceId == null ||
        !context.sourceScope.contains(generation.sourceId)) {
      throw StateError('Permission result invalidation scope is unavailable.');
    }
    queryPlans().invalidateSession(event.session, generation);
    previews().invalidateSession(event.session, generation);
    results().invalidateSession(
      session: event.session,
      generation: generation,
      context: context,
    );
    qualityReports().invalidateAll();
  }
}

final class _W02PermissionCacheInvalidation
    implements PermissionCacheInvalidationPort {
  const _W02PermissionCacheInvalidation(this.cache);

  final ScopedQueryCache Function() cache;

  @override
  Future<void> invalidateCache(
    PermissionInvalidationEvent event,
    OperationContext context,
  ) async {
    context.checkActive();
    final generation = event.previousGeneration;
    if (context.projectId != generation.projectId) {
      throw StateError('Permission cache invalidation scope is unavailable.');
    }
    cache().invalidateProfile(generation.projectId, generation.profileId);
  }
}
