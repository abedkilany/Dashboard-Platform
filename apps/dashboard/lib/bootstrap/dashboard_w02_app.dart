import 'dart:async';
import 'dart:math' show min;

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/query_engine.dart'
    show CurrentQueryAuthority, RegisteredQueryExecutionBinding;
import 'package:material_ui/material_ui.dart' hide Page;

import '../features/catalog/catalog_selection_panel.dart';
import '../features/permissions/current_permission_dialog.dart';
import '../features/transformation/m_editor/m_editor_session.dart';
import '../features/transformation/m_editor/m_editor_workspace.dart';
import 'dashboard_visual_page.dart';
import 'project_source_workspace.dart';
import 'project_transform_workspace.dart';
import 'sources/project_source_bundle.dart';
import 'sources/project_sql_server_session_pool.dart';
import 'sql_server_w02_composition.dart';

/// Authenticated session owners supply fresh contexts and retain session
/// ownership. The catalog route owns its preview lease.
final class DashboardW02App extends StatelessWidget {
  const DashboardW02App({
    super.key,
    required this.runtime,
    required this.profileId,
    required this.generation,
    required this.session,
    required this.sourceBundle,
    this.visualId,
    required this.newContext,
    this.localImport,
    this.loadVisual,
    this.resolveTransformInputs,
    this.sqlServerPool,
    this.projectContext,
    this.openSqlCatalog,
    this.openTransformEditor,
    this.adoptTransformInput,
    this.embedded = false,
  });
  final SqlServerW02Runtime runtime;
  final String profileId;
  final SourceGenerationStamp generation;
  final SessionRef session;
  final ProjectSourceBundle sourceBundle;
  final VisualId? visualId;
  final OperationContext Function() newContext;
  final Widget? localImport;
  final LoadDashboardVisual? loadVisual;
  final ResolveTransformInputs? resolveTransformInputs;
  final ProjectSqlServerSessionPool? sqlServerPool;
  final OperationContext Function()? projectContext;
  final Widget Function(ProjectSqlServerBinding)? openSqlCatalog;
  final Widget Function()? openTransformEditor;
  final Future<bool> Function(String, QueryResultRef, OperationContext)?
      adoptTransformInput;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final workspace = _CatalogWorkspace(
      key: ValueKey(generation.projectId + ':' + session.value),
      app: this,
    );
    return embedded ? workspace : MaterialApp(title: 'Dashboard', home: workspace);
  }
}

final class _CatalogWorkspace extends StatefulWidget {
  const _CatalogWorkspace({super.key, required this.app});
  final DashboardW02App app;
  @override
  State<_CatalogWorkspace> createState() => _CatalogWorkspaceState();
}

final class _CatalogWorkspaceState extends State<_CatalogWorkspace> {
  List<CatalogDatabase> databases = const [];
  String? databaseCursor;
  bool onLaterObjectPage = false;
  String? database, table, error;
  SchemaSnapshot? schema;
  final columns = <ColumnId>{};
  QueryBatch? preview;
  String? previewCursor;
  QueryResultRef? ref;
  OperationContext? previewContext;
  bool directResult = false;
  Timer? resultExpiry;
  OperationContext? activePreviewRequest;
  StreamSubscription<QueryResultRevocation>? revocations;
  bool busy = false;
  int epoch = 0;

  @override
  void initState() {
    super.initState();
    unawaited(loadDatabases());
  }

  bool current(int version) => mounted && epoch == version;

  void releasePreview() {
    activePreviewRequest?.cancellation.cancel();
    activePreviewRequest = null;
    final old = ref;
    final context = previewContext;
    final wasDirect = directResult;
    directResult = false;
    resultExpiry?.cancel();
    resultExpiry = null;
    ref = null;
    previewContext = null;
    unawaited(revocations?.cancel());
    revocations = null;
    preview = null;
    previewCursor = null;
    if (old != null && context != null) {
      unawaited(wasDirect
          ? widget.app.runtime.results.releaseResult(old, context)
          : widget.app.runtime.catalogPreview.releasePreviewResult(old, context));

    }
  }


  void armResultExpiry(ResultPageLease lease) {
    resultExpiry?.cancel();
    final remaining = lease.expiresAt.difference(DateTime.now().toUtc());
    resultExpiry = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      () {
        if (!mounted || ref?.value != lease.ref.value) return;
        ++epoch;
        releasePreview();
        setState(() {
          busy = false;
          error = 'Result access expired.';
        });
      },
    );
  }

  Future<void> loadDatabases({String? cursor}) async {
    final version = ++epoch;
    releasePreview();
    setState(() {
      busy = true;
      error = null;
      database = null;
      table = null;
      schema = null;
      onLaterObjectPage = false;
      columns.clear();
      databases = const [];
      databaseCursor = null;
    });
    try {
      final app = widget.app;
      final result = await app.runtime.catalogDiscovery.listDatabases(
        profileId: app.profileId,
        generation: app.generation,
        session: app.session,
        page: PageRequest(limit: 100, cursor: cursor),
        context: app.newContext(),
      );
      if (!current(version)) return;
      setState(() {
        busy = false;
        if (result is EngineSuccess<Page<CatalogDatabase>>) {
          databases = result.value.items;
          databaseCursor = result.value.nextCursor;
        } else {
          error = 'Database access is unavailable.';
        }
      });
    } on Object {
      if (current(version))
        setState(() {
          busy = false;
          error = 'Database access is unavailable.';
        });
    }
  }

  Future<void> selectDatabase(String? id, {String? cursor}) async {
    final version = ++epoch;
    releasePreview();
    setState(() {
      database = id;
      table = null;
      schema = null;
      onLaterObjectPage = cursor != null;
      columns.clear();
      error = null;
      busy = id != null;
    });
    if (id == null) return;
    try {
      final app = widget.app;
      final result = await app.runtime.catalogDiscovery.schema(
        profileId: app.profileId,
        generation: app.generation,
        session: app.session,
        databaseId: id,
        page: PageRequest(limit: 100, cursor: cursor),
        context: app.newContext(),
      );
      if (!current(version)) return;
      setState(() {
        busy = false;
        if (result is EngineSuccess<SchemaSnapshot>) {
          schema = result.value;
        } else {
          error = 'Schema access is unavailable.';
        }
      });
    } on Object {
      if (current(version))
        setState(() {
          busy = false;
          error = 'Schema access is unavailable.';
        });
    }
  }

  void selectTable(String? id) {
    ++epoch;
    releasePreview();
    setState(() {
      table = id;
      columns.clear();
      error = null;
      busy = false;
    });
  }

  void selectColumn(ColumnId id, bool selected) {
    ++epoch;
    releasePreview();
    setState(() {
      if (selected) {
        columns.add(id);
      } else {
        columns.remove(id);
      }
      error = null;
      busy = false;
    });
  }

  Future<void> loadPreview({String? cursor}) async {
    final db = database, object = table, snapshot = schema;
    if (db == null || object == null || snapshot == null || columns.isEmpty)
      return;
    final version = ++epoch;
    releasePreview();
    final app = widget.app;
    final context = app.newContext();
    activePreviewRequest = context;
    final projection = Projection(
      schemaVersion: 2,
      columns: columns.toList(growable: false),
      schemaFingerprint: snapshot.fingerprint,
    );
    final page = PageRequest(
      limit: min(100, context.budget?.maxRows ?? 100),
      cursor: cursor,
    );
    QueryResultRef? produced;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await for (final result in app.runtime.catalogPreview.previewAuthorized(
        profileId: app.profileId,
        generation: app.generation,
        session: app.session,
        databaseId: db,
        tableId: object,
        projection: projection,
        page: page,
        context: context,
      )) {
        if (result is! EngineSuccess<QueryResultRef>) break;
        produced = result.value;
        if (!current(version)) break;
        final resolved = await app.runtime.catalogPreview.resolvePreviewResult(
          ref: produced,
          profileId: app.profileId,
          generation: app.generation,
          session: app.session,
          databaseId: db,
          tableId: object,
          projection: projection,
          page: page,
          context: context,
        );
        if (!current(version) || resolved is! EngineSuccess<ResultPageLease>)
          break;
        ref = produced;
        previewContext = context;
        produced = null;
        armResultExpiry(resolved.value);
        final owned = ref!;
        revocations = app.runtime.catalogPreview
            .watchPreviewRevocations(owned, context)
            .listen((_) {
              if (mounted && identical(ref, owned)) {
                releasePreview();
                setState(() {
                  error = 'Preview access was revoked.';
                });
              }
            });
        setState(() {
          preview = resolved.value.page.maskedBatchForErrorAwareProcessing;
          previewCursor = preview?.continuation;
        });
        break;
      }
    } on Object {
      if (current(version))
        setState(() {
          error = 'Preview is unavailable.';
        });
    } finally {
      if (identical(activePreviewRequest, context)) {
        activePreviewRequest = null;
      }
      if (produced != null)
        await app.runtime.catalogPreview.releasePreviewResult(
          produced,
          context,
        );
      if (current(version)) {
        setState(() {
          busy = false;
          if (preview == null) error ??= 'Preview is unavailable.';
        });
      }
    }
  }

  Future<void> refreshDirectQuery() async {
    final db = database, object = table, snapshot = schema;
    final app = widget.app;
    final selectedColumns = List<ColumnId>.unmodifiable(columns);
    if (db == null ||
        object == null ||
        snapshot == null ||
        selectedColumns.isEmpty) {
      return;
    }
    final version = ++epoch;
    releasePreview();
    final context = app.newContext();
    activePreviewRequest = context;
    setState(() {
      busy = true;
      error = null;
    });
    QueryResultRef? produced;
    try {
      final limit = min(100, context.budget?.maxRows ?? 100);
      if (limit < 1) throw StateError('Query budget is unavailable.');
      final issued = await app.runtime.queryAuthorizer.issue(
        session: app.session,
        generation: app.generation,
        databaseId: db,
        tableId: object,
        projection: Projection(
          schemaVersion: 2,
          columns: selectedColumns,
          schemaFingerprint: snapshot.fingerprint,
        ),
        rowLimit: limit,
        page: PageRequest(limit: limit),
        context: context,
      );
      context.checkActive();
      if (!current(version)) return;
      if (issued is! EngineSuccess<AuthorizedPlan>) {
        throw StateError('DirectQuery authorization is unavailable.');
      }
      await for (final result in app.runtime.results.executeFreshWithProvenance(
        issued.value,
        context,
      )) {
        if (result is EngineFailed<QueryResultRef>) {
          if (result.failure.code == 'query.operation_timeout') {
            throw const OperationDeadlineExceeded();
          }
          if (result.failure.code == 'query.operation_cancelled') {
            throw const OperationCancelled();
          }
          throw StateError('DirectQuery refresh was denied.');
        }
        if (result is! EngineSuccess<QueryResultRef>) {
          throw StateError('DirectQuery refresh was denied.');
        }
        produced = result.value;
        context.checkActive();
        if (!current(version)) return;
        final resolved = await app.runtime.results.resolveCurrentResultPage(
          produced,
          context,
        );
        context.checkActive();
        if (!current(version) || resolved is! EngineSuccess<ResultPageLease>) {
          throw StateError('DirectQuery result is no longer authorized.');
        }
        final prior = ref;
        final priorContext = previewContext;
        ref = produced;
        produced = null;
        previewContext = context;
        directResult = true;
        armResultExpiry(resolved.value);
        preview = resolved.value.page.maskedBatchForErrorAwareProcessing;
        previewCursor = null;
        if (prior != null && priorContext != null) {
          unawaited(app.runtime.results.releaseResult(prior, priorContext));
        }
        final owned = ref!;
        unawaited(revocations?.cancel());
        revocations = app.runtime.results.watchRevocations(context).listen((
          event,
        ) {
          if (mounted &&
              identical(ref, owned) &&
              event.ref.value == owned.value) {
            releasePreview();
            setState(() => error = 'DirectQuery access was revoked.');
          }
        });
        setState(() {
          busy = false;
          error = null;
        });
      }
      if (current(version) && busy) {
        setState(() {
          busy = false;
          error = 'DirectQuery returned no registered result.';
        });
      }
    } on Object catch (failure) {
      if (current(version)) {
        releasePreview();
        setState(() {
          busy = false;
          error = failure is OperationDeadlineExceeded
              ? 'DirectQuery refresh timed out.'
              : failure is OperationCancelled
                  ? 'DirectQuery refresh cancelled.'
                  : 'DirectQuery refresh is unavailable.';
        });
      }
    } finally {
      if (produced != null) {
        try {
          await app.runtime.results.releaseResult(produced, context);
        } on Object {
          // Failed or revoked pages are already hidden by the registry.
        }
      }
      if (identical(activePreviewRequest, context)) activePreviewRequest = null;
    }
  }

  Future<void> selectCurrentResult() async {
    final inputId = table;
    final selected = ref;
    final owner = previewContext;
    final adopt = widget.app.adoptTransformInput;
    if (!directResult || inputId == null || selected == null ||
        owner == null || adopt == null || busy) return;
    final version = ++epoch;
    setState(() => busy = true);
    var accepted = false;
    try {
      accepted = await adopt(inputId, selected, owner);
    } on Object {
      accepted = false;
    }
    if (!current(version)) return;
    if (accepted) {
      // Ownership moved to the project. Clear the UI without revoking it.
      ref = null;
      releasePreview();
    }
    setState(() {
      busy = false;
      error = accepted
          ? 'Current complete query selected for M transformations.'
          : 'Only a complete, currently authorized query can be selected.';
    });
  }

  Future<MEditorFoldAttempt> _tryFoldPipeline(
    StoredTransformPipeline pipeline, {
    required DatabaseId databaseId,
    required OperationContext operation,
  }) async {
    final app = widget.app;
    final runtime = app.runtime;
    final plan = pipeline.plan;
    if (plan.declaredInputs.length != 1 ||
        operation.sourceScope.length != 1 ||
        operation.sourceScope.single != app.generation.sourceId) {
      return const MEditorFoldUnavailable('folding.multipleSources');
    }
    final tableId = plan.declaredInputs.single;
    if (tableId.isEmpty || tableId.contains('\u0000')) {
      return const MEditorFoldRejected(
        EngineFailure(
          code: 'folding.input_invalid',
          message: 'Current transformation input is unavailable.',
        ),
      );
    }
    final schemaResult = await runtime.currentSchema.resolve(
      app.session,
      app.generation,
      databaseId,
      <TableId>[tableId],
      operation,
    );
    operation.checkActive();
    if (schemaResult is! EngineSuccess<SchemaSnapshot> ||
        schemaResult.value.sourceId != app.generation.sourceId ||
        schemaResult.value.databaseId != databaseId ||
        schemaResult.value.tables.length != 1 ||
        schemaResult.value.tables.single.id != tableId ||
        schemaResult.value.nextCursor != null) {
      return const MEditorFoldRejected(
        EngineFailure(
          code: 'folding.schema_unavailable',
          message: 'Current authorized input schema is unavailable.',
        ),
      );
    }
    final folded = await runtime.transformFolding.foldStructured(
      plan,
      <String, SchemaSnapshot>{tableId: schemaResult.value},
      operation,
    );
    operation.checkActive();
    if (folded is EngineFailed<QueryPlan>) {
      const safeFallbackCodes = <String>{
        'folding.unsupportedPlan',
        'folding.unsupportedSemantics',
        'folding.invalidArguments',
        'folding.invalidProjection',
        'folding.groupAggregateSemanticsUnavailable',
        'folding.integerSumProviderWidthUnavailable',
        'folding.decimalSumPrecisionScaleUnavailable',
        'folding.groupLimitExceedsPageBudget',
        'folding.groupOverflowConsumerUnavailable',
        'transform.foldingUnsupported',
      };
      return safeFallbackCodes.contains(folded.failure.code)
          ? MEditorFoldUnavailable(folded.failure.code)
          : MEditorFoldRejected(folded.failure);
    }
    final candidate = (folded as EngineSuccess<QueryPlan>).value;
    if (candidate.sourceScopes.length != 1 ||
        candidate.sourceScopes.single != app.generation.sourceId ||
        candidate.securityScope.principalId != operation.principalId ||
        candidate.securityScope.roleId != operation.roleId ||
        candidate.revision != operation.modelRevision) {
      return const MEditorFoldRejected(
        EngineFailure(
          code: 'folding.binding_mismatch',
          message: 'Current transformation authority changed.',
        ),
      );
    }
    final maxGroups = _foldedMaxGroups(candidate.ast.fields);
    final page = PageRequest(limit: candidate.limit);
    final EngineResult<AuthorizedPlan> authorized;
    if (maxGroups != null) {
      authorized = await runtime.queryAuthorizer.issueFolded(
        plan: candidate,
        maxGroups: maxGroups,
        session: app.session,
        generation: app.generation,
        databaseId: databaseId,
        tableId: tableId,
        page: page,
        context: operation,
      );
    } else if (_containsFoldedAggregate(candidate.ast.fields)) {
      if (candidate.limit != 1) {
        return const MEditorFoldRejected(
          EngineFailure(
            code: 'folding.globalAggregatePageInvalid',
            message: 'Current grouped query page is unavailable.',
          ),
        );
      }
      authorized = await runtime.queryAuthorizer.issueGlobalAggregate(
        plan: candidate,
        session: app.session,
        generation: app.generation,
        databaseId: databaseId,
        tableId: tableId,
        page: const PageRequest(limit: 1),
        context: operation,
      );
    } else {
      final sourceId = app.generation.sourceId;
      if (sourceId == null || candidate.limit < 1 || candidate.limit > 1000) {
        return const MEditorFoldRejected(
          EngineFailure(
            code: 'folding.page_unavailable',
            message: 'Current query page is unavailable.',
          ),
        );
      }
      final authority = await runtime.authorityResolver.authorizeAndResolve(
        session: app.session,
        generation: app.generation,
        databaseId: databaseId,
        tableIds: <TableId>[tableId],
        scopes: <RequiredScope>[
          RequiredScope(
            schemaVersion: 1,
            resource: SecurityResource(
              kind: ReadPermissionOperations.sourceResource,
              id: sourceId,
            ),
            operations: const <String>[ReadPermissionOperations.catalogRead],
          ),
          RequiredScope(
            schemaVersion: 1,
            resource: SecurityResource(
              kind: ReadPermissionOperations.databaseResource,
              id: databaseId,
            ),
            operations: const <String>[ReadPermissionOperations.catalogRead],
          ),
          RequiredScope(
            schemaVersion: 1,
            resource: SecurityResource(
              kind: ReadPermissionOperations.tableResource,
              id: tableId,
            ),
            operations: const <String>[ReadPermissionOperations.queryRead],
          ),
        ],
        context: operation,
      );
      operation.checkActive();
      if (authority is! EngineSuccess<CurrentQueryAuthority>) {
        return const MEditorFoldRejected(
          EngineFailure(
            code: 'folding.authorization_denied',
            message: 'Current query authority is unavailable.',
          ),
        );
      }
      authorized = await runtime.queryPlans.issueBound(
        proposed: candidate,
        session: app.session,
        generation: app.generation,
        databaseId: databaseId,
        tableIds: <TableId>[tableId],
        page: page,
        authority: authority.value,
        authorityResolver: runtime.authorityResolver,
        context: operation,
      );
    }
    operation.checkActive();
    if (authorized is! EngineSuccess<AuthorizedPlan>) {
      return MEditorFoldRejected(
        (authorized as EngineFailed<AuthorizedPlan>).failure,
      );
    }
    final binding = await runtime.queryExecution.resolveBinding(
      authorized.value, operation,
    );
    if (binding is! EngineSuccess<RegisteredQueryExecutionBinding>) {
      return const MEditorFoldRejected(EngineFailure(
        code: 'folding.binding_unavailable',
        message: 'Current folded query binding is unavailable.',
      ));
    }
    final identity = QueryPlanIdentity(
      planId: binding.value.planIdentity,
      revision: binding.value.plan.revision,
      schemaFingerprint: binding.value.authority.schema.fingerprint,
    );
    final results = <QueryResultRef>[];
    var handedOff = false;
    try {
      EngineFailure? failure;
      await for (final result in runtime.results.executeFreshWithProvenance(
        authorized.value,
        operation,
      )) {
        if (result is EngineSuccess<QueryResultRef>) {
          results.add(result.value);
        } else if (result is EngineFailed<QueryResultRef>) {
          failure = result.failure;
        }
        operation.checkActive();
      }
      if (failure != null || results.length != 1) {
        return MEditorFoldRejected(
          failure ?? const EngineFailure(
            code: 'folding.result_unavailable',
            message: 'Current folded result is unavailable.',
          ),
        );
      }
      handedOff = true;
      return MEditorFoldExecuted(results.single, queryIdentity: identity);
    } finally {
      if (!handedOff) {
        for (final ref in results) {
          await runtime.results.releaseResult(ref, operation);
        }
      }
    }
  }

  int? _foldedMaxGroups(Map<String, Object?> ast) {
    int? inspect(Object? value) {
      if (value is Map<String, Object?>) {
        if (value['op'] == 'aggregate' && value['maxGroups'] is int) {
          return value['maxGroups'] as int;
        }
        for (final child in value.values) {
          final maxGroups = inspect(child);
          if (maxGroups != null) return maxGroups;
        }
      } else if (value is Iterable<Object?>) {
        for (final child in value) {
          final maxGroups = inspect(child);
          if (maxGroups != null) return maxGroups;
        }
      }
      return null;
    }

    return inspect(ast);
  }

  bool _containsFoldedAggregate(Map<String, Object?> ast) {
    bool inspect(Object? value) {
      if (value is Map<String, Object?>) {
        if (value['op'] == 'aggregate') return true;
        return value.values.any(inspect);
      }
      if (value is Iterable<Object?>) return value.any(inspect);
      return false;
    }

    return inspect(ast);
  }

  @override
  void dispose() {
    ++epoch;
    releasePreview();
    super.dispose();
  }

  Future<void> _showPermissions() async {
    final selected = switch ((database, table)) {
      (_, final tableId?) => SecurityResource(kind: 'table', id: tableId),
      (final databaseId?, null) => SecurityResource(
        kind: 'database',
        id: databaseId,
      ),
      _ => SecurityResource(
        kind: 'source',
        id: widget.app.generation.sourceId!,
      ),
    };
    setState(releasePreview);
    final app = widget.app;
    await showDialog<void>(
      context: context,
      builder: (_) => CurrentPermissionDialog(
        resourceKind: selected.kind,
        newContext: app.newContext,
        readReport: (operation) =>
            app.runtime.readPermissionReport(app.session, selected, operation),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Data catalog'),
      actions: [
        if (widget.app.loadVisual case final loadVisual?)
          IconButton(
            onPressed: busy
                ? null
                : () {
                    final app = widget.app;
                    final operation = app.newContext();
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => DashboardVisualPage(
                          runtime: app.runtime,
                          operation: operation,
                          newOperation: app.newContext,
                          visualId: app.visualId,
                          availableColumnIds: columns.toList(growable: false),
                          load: (operation) => loadVisual(
                            app.runtime,
                            app.session,
                            app.generation,
                            operation,
                          ),
                        ),
                      ),
                    );
                  },
            tooltip: 'Open visual',
            icon: const Icon(Icons.insert_chart_outlined),
          ),
        if (widget.app.openTransformEditor case final editor?)
          IconButton(
            tooltip: 'Open project M editor',
            onPressed: busy ? null : () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => editor()),
            ),
            icon: const Icon(Icons.playlist_add_check),
          ),
        if (widget.app.adoptTransformInput != null)
          IconButton(
            tooltip: 'Select current complete DirectQuery for transformations',
            onPressed: busy || !directResult || ref == null
                ? null : selectCurrentResult,
            icon: const Icon(Icons.playlist_add),
          ),
        if (widget.app.resolveTransformInputs case final resolveInputs?)
          IconButton(
            onPressed: busy
                ? null
                : () {
                    final app = widget.app;
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => ProjectTransformWorkspace(
                          replay: ProjectTransformReplay(
                            pipelines: app.runtime.transformPipelines,
                            results: app.runtime.results,
                          ),
                          newContext: app.newContext,
                          resolveInputs: resolveInputs,
                        ),
                      ),
                    );
                  },
            tooltip: 'Open saved transformations',
            icon: const Icon(Icons.auto_fix_high_outlined),
          ),
        if (widget.app.resolveTransformInputs != null)
          IconButton(
            onPressed: busy || database == null || table == null
                ? null
                : () {
                    final app = widget.app;
                    final selectedDatabase = database!;
                    final selectedTableIds = schema?.tables
                        .map((candidate) => candidate.id)
                        .toList(growable: true);
                    if (selectedTableIds == null || selectedTableIds.isEmpty) {
                      return;
                    }
                    selectedTableIds.sort();
                    if (selectedTableIds.length > 64) {
                      selectedTableIds.removeRange(64, selectedTableIds.length);
                    }
                    final tablesById = {
                      for (final candidate in schema!.tables)
                        candidate.id: candidate,
                    };
                    final sourceAliases = <String, String>{
                      for (
                        var index = 0;
                        index < selectedTableIds.length;
                        index++
                      )
                        (index == 0 ? 'Source' : 'Source${index + 1}'):
                            tablesById[selectedTableIds[index]]!.physicalName,
                    };
                    final session = MEditorSession(
                      pipelines: app.runtime.transformPipelines,
                      newContext: app.newContext,
                      resolveProjectRevision:
                          app.runtime.resolveProjectRevision,
                      resolveCompiler: (operation) =>
                          app.runtime.resolveMSourceCompiler(
                            session: app.session,
                            generation: app.generation,
                            databaseId: selectedDatabase,
                            tableIds: selectedTableIds,
                            context: operation,
                          ),
                    );
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => MEditorWorkspace(
                          session: session,
                          results: app.runtime.results,
                          sourceAliases: sourceAliases,
                          tryFold: (pipeline, operation) => _tryFoldPipeline(
                            pipeline,
                            databaseId: selectedDatabase,
                            operation: operation,
                          ),
                          resolveInputs: (pipeline, operation) =>
                              app.resolveTransformInputs!(pipeline, operation),
                        ),
                      ),
                    );
                  },
            tooltip: 'Edit M query',
            icon: const Icon(Icons.code_outlined),
          ),
        IconButton(
          onPressed: busy || table == null || columns.isEmpty
              ? null
              : refreshDirectQuery,
          tooltip: 'Refresh from source',
          icon: const Icon(Icons.sync),
        ),
        IconButton(
          onPressed: busy
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => ProjectSourceWorkspace(
                      registry: widget.app.sourceBundle.registry,
                      apiRoutes: widget.app.sourceBundle.apiRoutes,
                      newContext: widget.app.projectContext ?? widget.app.newContext,
                      sqlServerPool: widget.app.sqlServerPool,
                      localImport: widget.app.localImport,
                      openSqlCatalog: widget.app.openSqlCatalog,
                      openTransformEditor: widget.app.openTransformEditor,
                    ),
                  ),
                ),
          tooltip: 'Project sources',
          icon: const Icon(Icons.storage_outlined),
        ),
        IconButton(
          onPressed: busy ? null : _showPermissions,
          tooltip: 'Inspect current permissions',
          icon: const Icon(Icons.verified_user_outlined),
        ),
        if (widget.app.localImport case final workspace?)
          IconButton(
            tooltip: 'Import local data',
            icon: const Icon(Icons.file_open),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (context) => Scaffold(
                  appBar: AppBar(title: const Text('Import local data')),
                  body: workspace,
                ),
              ),
            ),
          ),
        IconButton(
          onPressed: busy ? null : loadDatabases,
          tooltip: 'Refresh databases',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: CatalogSelectionPanel(
              databases: databases,
              selectedDatabaseId: database,
              schema: schema,
              selectedObjectId: table,
              selectedColumns: columns,
              preview: preview,
              previewAllowed: table != null && columns.isNotEmpty,
              busy: busy,
              errorMessage: error,
              onDatabaseChanged: selectDatabase,
              onObjectChanged: selectTable,
              onColumnChanged: selectColumn,
              onPreview: () => loadPreview(),
              onNextDatabases: switch (databaseCursor) {
                final cursor? => () => loadDatabases(cursor: cursor),
                null => null,
              },
              onNextObjects: switch ((database, schema?.nextCursor)) {
                (final id?, final cursor?) => () => selectDatabase(
                  id,
                  cursor: cursor,
                ),
                _ => null,
              },
              onFirstObjects: switch ((database, onLaterObjectPage)) {
                (final id?, true) => () => selectDatabase(id),
                _ => null,
              },
            ),
          ),
        ),
        if (previewCursor != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 16, bottom: 8),
              child: TextButton(
                onPressed: busy
                    ? null
                    : () => loadPreview(cursor: previewCursor),
                child: const Text('Next preview page'),
              ),
            ),
          ),
      ],
    ),
  );
}
