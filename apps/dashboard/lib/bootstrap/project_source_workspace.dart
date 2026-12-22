import 'dart:async';

import 'package:dashboard_connector_sqlite/sqlite.dart';
import 'package:dashboard_connector_web_api/web_api.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart' hide Page;

import 'project_relational_source.dart';
import 'sources/project_source_registry.dart';
import 'sources/project_sql_server_session_pool.dart';

/// Explicit source selector for project-owned relational, API and SQLite
/// adapters. Selecting a source creates a fresh single-source operation scope.
final class ProjectSourceWorkspace extends StatefulWidget {
  const ProjectSourceWorkspace({
    super.key,
    required this.registry,
    required this.apiRoutes,
    required this.newContext,
    this.localImport,
    this.sqlServerPool,
    this.openSqlCatalog,
    this.openTransformEditor,
  });

  final ProjectSourceRegistry registry;
  final ProjectApiRouteRepository apiRoutes;
  final OperationContext Function() newContext;
  final Widget? localImport;
  final ProjectSqlServerSessionPool? sqlServerPool;
  final Widget Function(ProjectSqlServerBinding)? openSqlCatalog;
  final Widget Function()? openTransformEditor;

  @override
  State<ProjectSourceWorkspace> createState() => _ProjectSourceWorkspaceState();
}

final class _ProjectSourceWorkspaceState extends State<ProjectSourceWorkspace> {
  List<ProjectSourceBinding> _sources = const [];
  List<ConnectionProfile> _sqlProfiles = const [];
  Set<String> _connectedSqlProfiles = const {};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sources = await widget.registry.list(widget.newContext());
      final sqlProfiles = widget.sqlServerPool == null
          ? const <ConnectionProfile>[]
          : await widget.sqlServerPool!.listProfiles(widget.newContext());
      final connected = <String>{};
      for (final profile in sqlProfiles) {
        if (await widget.sqlServerPool!.current(
              profile.id,
              widget.newContext(),
            ) !=
            null) {
          connected.add(profile.id);
        }
      }
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _sqlProfiles = sqlProfiles;
        _connectedSqlProfiles = connected;
        _busy = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _sources = const [];
        _busy = false;
        _error = 'Current project sources are unavailable.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Project sources'),
      actions: [
        if (widget.openTransformEditor case final editor?)
          IconButton(
            tooltip: 'Open project M editor',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => editor()),
            ),
            icon: const Icon(Icons.code_outlined),
          ),
        if (widget.localImport case final workspace?)
          IconButton(
            tooltip: 'Open local import',
            onPressed: () =>
                Navigator.of(context)
                    .push<void>(MaterialPageRoute(builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Import local data')),
                      body: workspace,
                    ))),
            icon: const Icon(Icons.file_open),
          ),
        IconButton(
          tooltip: 'Refresh sources',
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: _busy
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Center(child: Text(_error!))
        : _sources.isEmpty && _sqlProfiles.isEmpty
        ? const Center(child: Text('No supported sources are available.'))
        : ListView(
            children: [
              for (final profile in _sqlProfiles)
                ListTile(
                  leading: const Icon(Icons.storage_outlined),
                  title: Text(profile.name),
                  subtitle: Text(
                    _connectedSqlProfiles.contains(profile.id)
                        ? 'SQL Server · connected to current profile generation'
                        : 'SQL Server · independent session available',
                  ),
                  onTap: widget.openSqlCatalog == null || _busy
                      ? null : () => _openSql(profile.id),
                  trailing: IconButton(
                    tooltip: _connectedSqlProfiles.contains(profile.id)
                        ? 'Close SQL Server session'
                        : 'Connect SQL Server session',
                    onPressed: _busy
                        ? null
                        : () => _toggleSqlSession(profile.id),
                    icon: Icon(
                      _connectedSqlProfiles.contains(profile.id)
                          ? Icons.link_off
                          : Icons.link,
                    ),
                  ),
                ),
              for (final source in _sources)
                ListTile(
                  leading: const Icon(Icons.storage_outlined),
                  title: Text(source.displayName),
                  subtitle: Text(
                    '${source.providerId} · ${source.lifecycle.name} · '
                    '${source.capabilities.join(', ')}',
                  ),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => _ProjectSourcePage(
                        registry: widget.registry,
                        apiRoutes: widget.apiRoutes,
                        source: source,
                        newContext: widget.newContext,
                      ),
                    ),
                  ),
                ),
            ],
          ),
  );

  Future<void> _openSql(String profileId) async {
    final pool = widget.sqlServerPool;
    final open = widget.openSqlCatalog;
    if (pool == null || open == null) return;
    try {
      final binding = await pool.connect(profileId, widget.newContext());
      if (!mounted) return;
      if (binding == null) {
        setState(() => _error = 'SQL Server session is unavailable.');
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => open(binding)),
      );
      if (mounted) await _load();
    } on Object {
      if (mounted) setState(() => _error = 'SQL Server catalog is unavailable.');
    }
  }

  Future<void> _toggleSqlSession(String profileId) async {
    final pool = widget.sqlServerPool;
    if (pool == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final context = widget.newContext();
      if (_connectedSqlProfiles.contains(profileId)) {
        await pool.closeProfile(profileId, context);
      } else if (await pool.connect(profileId, context) == null) {
        if (mounted) {
          setState(() => _error = 'SQL Server session could not be opened.');
        }
      }
    } on Object {
      if (mounted) {
        setState(
          () => _error = 'Current SQL Server session authority is unavailable.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }
}

final class _ProjectSourcePage extends StatefulWidget {
  const _ProjectSourcePage({
    required this.registry,
    required this.apiRoutes,
    required this.source,
    required this.newContext,
  });

  final ProjectSourceRegistry registry;
  final ProjectApiRouteRepository apiRoutes;
  final ProjectSourceBinding source;
  final OperationContext Function() newContext;

  @override
  State<_ProjectSourcePage> createState() => _ProjectSourcePageState();
}

final class _ProjectSourcePageState extends State<_ProjectSourcePage> {
  late final TextEditingController _schema = TextEditingController(
    text: widget.source.defaultSchema,
  );
  late final TextEditingController _projection = TextEditingController();
  List<String> _objects = const [];
  List<String> _apiRoutes = const [];
  SqliteSnapshotCatalog? _sqliteCatalog;
  bool _busy = false;
  String? _status;

  @override
  void dispose() {
    _schema.dispose();
    _projection.dispose();
    super.dispose();
  }

  Future<OperationContext?> _operation() =>
      widget.registry.sourceContext(widget.source, widget.newContext());

  Future<void> _loadCatalog() async {
    final context = await _operation();
    if (context == null) {
      setState(() => _status = 'Current source authority changed.');
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      if (widget.source.providerId == 'sqlite') {
        final catalog = await widget.registry.sqliteCatalog(
          source: widget.source,
          context: context,
        );
        if (!mounted) return;
        setState(() {
          _sqliteCatalog = catalog;
          _objects = catalog.tables.map((table) => table.name).toList();
          _status = 'Current SQLite catalog loaded.';
        });
      } else {
        final result = await widget.registry.relationalCatalog(
          source: widget.source,
          schema: _schema.text.trim(),
          context: context,
          limit: 100,
        );
        if (!mounted) return;
        if (result is! EngineSuccess<RelationalCatalogPage>) {
          setState(() => _status = 'Current catalog authority is unavailable.');
        } else {
          setState(() {
            _objects = result.value.objects
                .map((object) => object.name)
                .toList();
            _status = 'Current bounded catalog page loaded.';
          });
        }
      }
    } on Object {
      if (mounted) setState(() => _status = 'Source catalog is unavailable.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadApiRoutes() async {
    final context = await _operation();
    if (context == null) {
      setState(() => _status = 'Current source authority changed.');
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final policy = await widget.apiRoutes.read(
        widget.source.generation,
        context,
      );
      if (!mounted) return;
      setState(() {
        _apiRoutes = policy?.routes.keys.toList(growable: false) ?? const [];
        _status = policy == null
            ? 'No current API route policy is available.'
            : 'Current API route policy loaded.';
      });
    } on Object {
      if (mounted) setState(() => _status = 'API route policy is unavailable.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readApiRoute(String routeId) async {
    final context = await _operation();
    if (context == null) {
      setState(() => _status = 'Current source authority changed.');
      return;
    }
    final policy = await widget.apiRoutes.read(
      widget.source.generation,
      context,
    );
    if (policy == null || !policy.routes.containsKey(routeId)) {
      setState(() => _status = 'Current API route authority is unavailable.');
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    var rows = 0;
    try {
      await for (final page in widget.registry.apiReadPages(
        source: widget.source,
        alias: policy.alias,
        routeId: routeId,
        context: context,
        pageSize: 100,
      )) {
        context.checkActive();
        rows += page.length;
      }
      if (mounted)
        setState(() => _status = 'Authorized route read $rows rows.');
    } on Object {
      if (mounted)
        setState(() => _status = 'Current API route read is denied.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.source.displayName)),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('${widget.source.providerId} · ${widget.source.lifecycle.name}'),
        const SizedBox(height: 12),
        if (widget.source.providerId == 'web_api') ...[
          FilledButton(
            onPressed: _busy ? null : _loadApiRoutes,
            child: const Text('Load current API routes'),
          ),
          for (final route in _apiRoutes)
            ListTile(
              title: Text(route),
              trailing: const Icon(Icons.download_outlined),
              onTap: _busy ? null : () => _readApiRoute(route),
            ),
        ] else ...[
          if (widget.source.providerId != 'sqlite')
            TextField(
              controller: _schema,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Schema'),
            ),
          FilledButton(
            onPressed: _busy ? null : _loadCatalog,
            child: const Text('Load current catalog'),
          ),
          if (widget.source.providerId != 'sqlite')
            TextField(
              controller: _projection,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Columns to sample (comma separated)',
              ),
            ),
          for (final object in _objects)
            ListTile(
              title: Text(object),
              subtitle: const Text('Read a bounded current sample'),
              trailing: const Icon(Icons.visibility_outlined),
              onTap: _busy ? null : () => _readSample(object),
            ),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_status case final status?) Text(status),
      ],
    ),
  );

  Future<void> _readSample(String object) async {
    final context = await _operation();
    if (context == null) {
      setState(() => _status = 'Current source authority changed.');
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      if (widget.source.providerId == 'sqlite') {
        final catalog = _sqliteCatalog;
        SqliteSnapshotTable? table;
        for (final candidate
            in catalog?.tables ?? const <SqliteSnapshotTable>[]) {
          if (candidate.name == object) {
            table = candidate;
            break;
          }
        }
        if (catalog == null || table == null || table.columns.isEmpty) {
          setState(
            () => _status = 'Current SQLite table schema is unavailable.',
          );
          return;
        }
        final projection = table.columns
            .take(16)
            .map((column) => column.name)
            .toList(growable: false);
        final page = await widget.registry.sqliteReadPage(
          source: widget.source,
          expected: catalog.stamp,
          table: object,
          projection: projection,
          context: context,
          limit: 16,
        );
        context.checkActive();
        if (mounted) {
          setState(
            () => _status =
                'Authorized SQLite sample: ${page.rows.length} rows × '
                '${projection.length} columns (bounded to 16).',
          );
        }
      } else {
        final projection = _projection.text
            .split(',')
            .map((column) => column.trim())
            .where((column) => column.isNotEmpty)
            .toList(growable: false);
        if (projection.isEmpty || projection.length > 64) {
          setState(() => _status = 'Enter between 1 and 64 columns.');
          return;
        }
        final result = await widget.registry.relationalSample(
          source: widget.source,
          schema: _schema.text.trim(),
          table: object,
          projection: projection,
          context: context,
          limit: 16,
        );
        context.checkActive();
        if (result is! EngineSuccess<QueryBatch>) {
          setState(() => _status = 'Current sample authority is unavailable.');
        } else if (mounted) {
          setState(
            () => _status =
                'Authorized relational sample: ${result.value.rows.length} '
                'rows × ${projection.length} columns (bounded to 16 rows).',
          );
        }
      }
    } on Object {
      if (mounted)
        setState(() => _status = 'Current bounded sample is denied.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
