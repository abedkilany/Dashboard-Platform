import 'package:dashboard_connector_sqlite/sqlite.dart';
import 'package:dashboard_connector_web_api/web_api.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../project_relational_source.dart';

enum ProjectSourceLifecycle { oneShot, localSnapshot }

/// A source binding contains only current profile identity and declared
/// capabilities. It never retains credentials or represents a provider session.
final class ProjectSourceBinding {
  const ProjectSourceBinding({
    required this.sourceId,
    required this.generation,
    required this.providerId,
    required this.displayName,
    required this.defaultSchema,
    required this.lifecycle,
    required this.capabilities,
  });

  final String sourceId;
  final SourceGenerationStamp generation;
  final String providerId;
  final String displayName;
  final String defaultSchema;
  final ProjectSourceLifecycle lifecycle;
  final Set<String> capabilities;
}

/// Resolves each profile independently and routes only the bounded operations
/// implemented by its real adapter. Relational/API operations are one-shot;
/// SQLite reads a finalized local snapshot. There is no shared credential or
/// result cache in this registry.
final class ProjectSourceRegistry {
  ProjectSourceRegistry({
    required this.profiles,
    required this.relational,
    required this.api,
    required this.sqlite,
  });

  final ConnectionProfilePort profiles;
  final ProjectRelationalSource relational;
  final ProjectPaginatedApiSource api;
  final NativeSqliteSnapshotSource sqlite;
  final Map<String, ProjectSourceBinding> _bindings = {};
  bool _closed = false;

  Future<List<ProjectSourceBinding>> list(OperationContext context) async {
    _ensureOpen();
    context.checkActive();
    if (context.projectId?.isNotEmpty != true ||
        context.principalId?.isNotEmpty != true ||
        context.roleId?.isNotEmpty != true) {
      return const <ProjectSourceBinding>[];
    }
    final profiles = await this.profiles.list(context);
    context.checkActive();
    final bindings = <ProjectSourceBinding>[];
    for (final profile in profiles) {
      if (!_validProfile(profile, context)) continue;
      final binding = await resolve(profile.id, context);
      if (binding != null) bindings.add(binding);
    }
    return List<ProjectSourceBinding>.unmodifiable(bindings);
  }

  Future<ProjectSourceBinding?> resolve(
    String profileId,
    OperationContext context,
  ) async {
    _ensureOpen();
    context.checkActive();
    if (profileId.isEmpty ||
        context.projectId?.isNotEmpty != true ||
        context.principalId?.isNotEmpty != true ||
        context.roleId?.isNotEmpty != true) {
      return null;
    }
    final profile = await profiles.getById(profileId, context);
    context.checkActive();
    if (!_validProfile(profile, context)) return null;
    final sourceId = stableSourceId(profile!);
    final generation = SourceGenerationStamp(
      projectId: profile.projectId,
      profileId: profile.id,
      incarnationId: profile.incarnationId,
      profileRevision: profile.revision,
      sourceId: sourceId,
    );
    final capabilities = switch (profile.providerId) {
      'postgresql' ||
      'mysql' ||
      'mariadb' ||
      'oracle' => const {'catalog.read', 'sample.read'},
      'web_api' => const {'route.read'},
      'sqlite' => const {'catalog.read', 'snapshot.read'},
      _ => const <String>{},
    };
    if (capabilities.isEmpty) return null;
    final binding = ProjectSourceBinding(
      sourceId: sourceId,
      generation: generation,
      providerId: profile.providerId,
      displayName: profile.name,
      defaultSchema: _defaultSchema(profile),
      lifecycle: profile.providerId == 'sqlite'
          ? ProjectSourceLifecycle.localSnapshot
          : ProjectSourceLifecycle.oneShot,
      capabilities: capabilities,
    );
    _bindings[sourceId] = binding;
    return binding;
  }

  /// Explicitly selects one listed source and creates the narrow operation
  /// context required by its adapter. The source list itself grants no reads;
  /// each adapter still rechecks its own privacy, route, credential and ACL.
  Future<OperationContext?> sourceContext(
    ProjectSourceBinding source,
    OperationContext authenticatedContext,
  ) async {
    _ensureOpen();
    authenticatedContext.checkActive();
    if (authenticatedContext.projectId != source.generation.projectId ||
        authenticatedContext.principalId?.isNotEmpty != true ||
        authenticatedContext.roleId?.isNotEmpty != true ||
        !authenticatedContext.sourceScope.contains(source.sourceId) ||
        _bindings[source.sourceId] != source) {
      return null;
    }
    final profile = await profiles.getById(
      source.generation.profileId,
      authenticatedContext,
    );
    authenticatedContext.checkActive();
    if (!_validProfile(profile, authenticatedContext) ||
        profile!.providerId != source.providerId ||
        stableSourceId(profile) != source.sourceId ||
        profile.incarnationId != source.generation.incarnationId ||
        profile.revision != source.generation.profileRevision) {
      invalidate(source.sourceId);
      return null;
    }
    return OperationContext(
      correlationId: authenticatedContext.correlationId,
      requestId: authenticatedContext.requestId,
      cancellation: authenticatedContext.cancellation,
      deadline: authenticatedContext.deadline,
      projectId: authenticatedContext.projectId,
      principalId: authenticatedContext.principalId,
      roleId: authenticatedContext.roleId,
      sourceScope: <String>[source.sourceId],
      budget: authenticatedContext.budget,
      modelRevision: authenticatedContext.modelRevision,
    );
  }

  Future<EngineResult<RelationalCatalogPage>> relationalCatalog({
    required ProjectSourceBinding source,
    required String schema,
    required OperationContext context,
    int limit = 100,
    String? cursor,
  }) async {
    if (!source.capabilities.contains('catalog.read') ||
        !_relational(source.providerId)) {
      return const EngineResult.failure(
        EngineFailure(
          code: 'source.capability_unavailable',
          message: 'Current source catalog is unavailable.',
        ),
      );
    }
    final scoped = await _current(source, context);
    if (scoped == null) return _unavailable<RelationalCatalogPage>();
    return relational.catalog(
      generation: source.generation,
      schema: schema,
      context: scoped,
      limit: limit,
      cursor: cursor,
    );
  }

  Future<EngineResult<QueryBatch>> relationalSample({
    required ProjectSourceBinding source,
    required String schema,
    required String table,
    required List<String> projection,
    required OperationContext context,
    int limit = 100,
  }) async {
    if (!source.capabilities.contains('sample.read') ||
        !_relational(source.providerId)) {
      return const EngineResult.failure(
        EngineFailure(
          code: 'source.capability_unavailable',
          message: 'Current source sample is unavailable.',
        ),
      );
    }
    final scoped = await _current(source, context);
    if (scoped == null) return _unavailable<QueryBatch>();
    return relational.sample(
      generation: source.generation,
      schema: schema,
      table: table,
      projection: projection,
      context: scoped,
      limit: limit,
    );
  }

  Future<SqliteSnapshotCatalog> sqliteCatalog({
    required ProjectSourceBinding source,
    required OperationContext context,
  }) async {
    if (source.providerId != 'sqlite' ||
        !source.capabilities.contains('catalog.read')) {
      throw const SqliteSnapshotException('capability_unavailable');
    }
    final scoped = await _current(source, context);
    if (scoped == null)
      throw const SqliteSnapshotException('authority_changed');
    final catalog = await sqlite.catalog(source.generation, scoped);
    scoped.checkActive();
    if (await _current(source, context) == null) {
      throw const SqliteSnapshotException('authority_changed');
    }
    return catalog;
  }

  Future<SqliteSnapshotPage> sqliteReadPage({
    required ProjectSourceBinding source,
    required SqliteFileStamp expected,
    required String table,
    required List<String> projection,
    required OperationContext context,
    int offset = 0,
    int limit = 100,
  }) async {
    if (source.providerId != 'sqlite' ||
        !source.capabilities.contains('snapshot.read')) {
      throw const SqliteSnapshotException('capability_unavailable');
    }
    final scoped = await _current(source, context);
    if (scoped == null)
      throw const SqliteSnapshotException('authority_changed');
    return sqlite.readPage(
      generation: source.generation,
      expected: expected,
      table: table,
      projection: projection,
      context: scoped,
      offset: offset,
      limit: limit,
    );
  }

  Stream<List<Map<String, Object?>>> apiReadPages({
    required ProjectSourceBinding source,
    required String alias,
    required String routeId,
    required OperationContext context,
    int pageSize = 500,
  }) async* {
    if (source.providerId != 'web_api' ||
        !source.capabilities.contains('route.read')) {
      throw const ApiExecutionException('capability_unavailable');
    }
    final scoped = await _current(source, context);
    if (scoped == null) throw const ApiExecutionException('authority_changed');
    yield* api.readPages(
      profileId: source.generation.profileId,
      alias: alias,
      routeId: routeId,
      context: scoped,
      pageSize: pageSize,
    );
  }

  void invalidate(String sourceId) {
    if (sourceId.isEmpty || sourceId.contains('\u0000')) return;
    _bindings.remove(sourceId);
    relational.invalidateSource(sourceId);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _bindings.clear();
    relational.close();
  }

  Future<OperationContext?> _current(
    ProjectSourceBinding expected,
    OperationContext parent,
  ) async {
    _ensureOpen();
    parent.checkActive();
    final binding = _bindings[expected.sourceId];
    if (binding != expected ||
        parent.projectId != expected.generation.projectId ||
        !parent.sourceScope.contains(expected.sourceId)) {
      return null;
    }
    final profile = await profiles.getById(
      expected.generation.profileId,
      parent,
    );
    parent.checkActive();
    if (!_validProfile(profile, parent) ||
        profile!.providerId != expected.providerId ||
        stableSourceId(profile) != expected.sourceId ||
        profile.incarnationId != expected.generation.incarnationId ||
        profile.revision != expected.generation.profileRevision) {
      invalidate(expected.sourceId);
      return null;
    }
    return OperationContext(
      correlationId: parent.correlationId,
      requestId: parent.requestId,
      cancellation: parent.cancellation,
      deadline: parent.deadline,
      projectId: parent.projectId,
      principalId: parent.principalId,
      roleId: parent.roleId,
      sourceScope: <String>[expected.sourceId],
      budget: parent.budget,
      modelRevision: parent.modelRevision,
    );
  }

  static String stableSourceId(ConnectionProfile profile) =>
      '${profile.providerId}:${profile.projectId}:${profile.id}:${profile.incarnationId}';

  static bool _relational(String providerId) =>
      const {'postgresql', 'mysql', 'mariadb', 'oracle'}.contains(providerId);

  static String _defaultSchema(ConnectionProfile profile) {
    if (profile.providerId == 'postgresql') return 'public';
    if (profile.providerId == 'mysql' || profile.providerId == 'mariadb') {
      return profile.database ?? '';
    }
    if (profile.providerId == 'oracle') {
      final username = profile.parameters['username'];
      return username is TextParameterValue ? username.value : '';
    }
    return '';
  }

  static bool _validProfile(
    ConnectionProfile? profile,
    OperationContext context,
  ) =>
      profile != null &&
      profile.projectId == context.projectId &&
      profile.revision > 0 &&
      isValidProfileIncarnationId(profile.incarnationId);

  void _ensureOpen() {
    if (_closed) throw StateError('Project source registry is closed.');
  }

  EngineResult<T> _unavailable<T>() => const EngineResult.failure(
    EngineFailure(
      code: 'source.authority_unavailable',
      message: 'Current source authority is unavailable.',
    ),
  );
}
