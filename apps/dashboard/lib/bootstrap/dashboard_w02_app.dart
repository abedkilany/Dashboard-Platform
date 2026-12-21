import 'dart:async';
import 'dart:math' show min;

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart' hide Page;

import '../features/catalog/catalog_selection_panel.dart';
import '../features/permissions/current_permission_dialog.dart';
import 'dashboard_visual_page.dart';
import 'project_transform_workspace.dart';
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
    this.visualId,
    required this.newContext,
    this.localImport,
    this.loadVisual,
    this.resolveTransformInputs,
  });
  final SqlServerW02Runtime runtime;
  final String profileId;
  final SourceGenerationStamp generation;
  final SessionRef session;
  final VisualId? visualId;
  final OperationContext Function() newContext;
  final Widget? localImport;
  final LoadDashboardVisual? loadVisual;
  final ResolveTransformInputs? resolveTransformInputs;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Dashboard',
    home: _CatalogWorkspace(
      key: ValueKey(generation.projectId + ':' + session.value),
      app: this,
    ),
  );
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
    ref = null;
    previewContext = null;
    unawaited(revocations?.cancel());
    revocations = null;
    preview = null;
    previewCursor = null;
    if (old != null && context != null) {
      unawaited(
        widget.app.runtime.catalogPreview.releasePreviewResult(old, context),
      );
    }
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
