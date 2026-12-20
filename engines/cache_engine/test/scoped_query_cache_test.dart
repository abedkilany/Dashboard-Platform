import 'package:dashboard_cache_engine/src/scoped_query_cache.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

QueryCacheScope scope({
  String incarnation = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  String principal = 'u1',
  String? roleId = 'analyst',
  int profileRevision = 1,
  int grantRevision = 1,
}) {
  final generation = SourceGenerationStamp(
    projectId: 'p1',
    profileId: 'profile',
    incarnationId: incarnation,
    profileRevision: profileRevision,
    sourceId: 's1',
  );
  final privacy = SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 4,
    labelRevision: 2,
    purposeId: 'dashboard.query',
    audienceId: 'analyst',
    evidenceId: 'privacy-evidence-001',
  );
  return QueryCacheScope(
    projectId: 'p1',
    principalId: principal,
    roleId: roleId,
    sourceId: 's1',
    databaseId: 'db1',
    session: const SessionRef('opaque_session_reference_001'),
    profileId: 'profile',
    incarnationId: incarnation,
    profileRevision: profileRevision,
    schemaRevision: 2,
    schemaFingerprint: 'schema-fingerprint',
    privacy: privacy,
    purposeId: 'dashboard.query',
    audienceId: 'analyst',
    modelRevision: 3,
    policyRevision: 4,
    requiredTableIds: const {'t1'},
    grantRevisions: {'t1': grantRevision},
    tablePolicyRevisions: const {'t1': 4},
    canonicalQuery: 'q',
    canonicalParameters: '[]',
    effectiveFilters: '{}',
    mode: 'directQuery',
  );
}

OperationContext context(QueryCacheScope value) => OperationContext(
  correlationId: 'query',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: value.projectId,
  principalId: value.principalId,
  roleId: value.roleId,
  sourceScope: [value.sourceId],
  modelRevision: value.modelRevision,
);

QueryBatch batch() => QueryBatch(
  columns: const [QueryColumn(id: 'c1', name: 'Value', logicalType: 'text')],
  rows: const [
    [TextValue('ok')],
  ],
  partial: false,
);

void main() {
  test('misses after the current table grant is revoked', () async {
    final key = scope();
    final port = _CurrentGrantPort(_grant(key));
    final evidence = _CurrentCacheAuthority(key);
    final cache = ScopedQueryCache(
      authorization: port,
      resolveCurrentAuthority: evidence.resolve,
    );
    await cache.put(key, batch(), grants: [port.ref], context: context(key));
    port.revoked = true;
    await expectLater(
      cache.get(key, grants: [port.ref], context: context(key)),
      throwsStateError,
    );
  });

  test(
    'profile recreation with the same ID has a distinct cache identity',
    () async {
      final old = scope();
      final recreated = scope(incarnation: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb');
      final port = _CurrentGrantPort(_grant(old));
      final evidence = _CurrentCacheAuthority(old);
      final cache = ScopedQueryCache(
        authorization: port,
        resolveCurrentAuthority: evidence.resolve,
      );
      await cache.put(old, batch(), grants: [port.ref], context: context(old));
      port.snapshot = _grant(recreated);
      evidence.snapshot = CurrentQueryCacheAuthority(
        session: recreated.session,
        generation: recreated.generation,
        databaseId: recreated.databaseId,
        schemaRevision: recreated.schemaRevision,
        schemaFingerprint: recreated.schemaFingerprint,
        privacy: recreated.privacy,
      );
      expect(
        await cache.get(
          recreated,
          grants: [port.ref],
          context: context(recreated),
        ),
        isNull,
      );
    },
  );

  test('rejects a grant for a stale source generation', () async {
    final key = scope();
    final stale = SourceGenerationStamp(
      projectId: 'p1',
      profileId: 'profile',
      incarnationId: key.incarnationId,
      profileRevision: 2,
      sourceId: 's1',
    );
    final port = _CurrentGrantPort(_grant(key, generation: stale));
    final cache = ScopedQueryCache(
      authorization: port,
      resolveCurrentAuthority: _CurrentCacheAuthority(key).resolve,
    );
    await expectLater(
      cache.put(key, batch(), grants: [port.ref], context: context(key)),
      throwsStateError,
    );
  });

  test('separates principals and roles', () async {
    final one = scope();
    final other = scope(principal: 'u2', roleId: 'reviewer');
    final port = _CurrentGrantPort(_grant(one));
    final cache = ScopedQueryCache(
      authorization: port,
      resolveCurrentAuthority: _CurrentCacheAuthority(one).resolve,
    );
    await cache.put(one, batch(), grants: [port.ref], context: context(one));
    port.snapshot = _grant(other);
    expect(
      await cache.get(other, grants: [port.ref], context: context(other)),
      isNull,
    );
  });

  test('rejects empty role identity instead of aliasing it with no role', () {
    expect(() => scope(roleId: ''), throwsArgumentError);
  });

  test('separates entries after a permission grant revision change', () async {
    final original = scope();
    final nextGrant = scope(grantRevision: 2);
    final port = _CurrentGrantPort(_grant(original));
    final cache = ScopedQueryCache(
      authorization: port,
      resolveCurrentAuthority: _CurrentCacheAuthority(original).resolve,
    );
    await cache.put(
      original,
      batch(),
      grants: [port.ref],
      context: context(original),
    );
    port.snapshot = _grant(nextGrant);
    expect(
      await cache.get(
        nextGrant,
        grants: [port.ref],
        context: context(nextGrant),
      ),
      isNull,
    );
  });

  test(
    'enforces the result and aggregate cache byte budgets and accounting',
    () async {
      final key = scope();
      final port = _CurrentGrantPort(_grant(key));
      final cache = ScopedQueryCache(
        maxBytes: 128,
        authorization: port,
        resolveCurrentAuthority: _CurrentCacheAuthority(key).resolve,
      );
      final oversized = QueryBatch(
        columns: const [QueryColumn(id: 'c', name: 'c', logicalType: 'text')],
        rows: [
          <TypedValue>[TextValue(List.filled(100, 'x').join())],
        ],
        partial: false,
      );
      await expectLater(
        cache.put(key, oversized, grants: [port.ref], context: context(key)),
        throwsStateError,
      );
      await cache.put(key, batch(), grants: [port.ref], context: context(key));
      expect(cache.bytesUsed, greaterThan(0));
      cache.invalidatePrincipal('p1', 'u1');
      expect(cache.bytesUsed, 0);
    },
  );

  test('refuses to cache an incomplete page', () async {
    final key = scope();
    final port = _CurrentGrantPort(_grant(key));
    final cache = ScopedQueryCache(
      authorization: port,
      resolveCurrentAuthority: _CurrentCacheAuthority(key).resolve,
    );
    final incomplete = QueryBatch(
      columns: const [],
      rows: const [],
      continuation: 'next-page',
      partial: true,
    );
    await expectLater(
      cache.put(key, incomplete, grants: [port.ref], context: context(key)),
      throwsStateError,
    );
  });

  test('re-resolves every table grant before each cache operation', () async {
    final key = scope();
    final port = _CurrentGrantPort(_grant(key));
    final evidence = _CurrentCacheAuthority(key);
    final cache = ScopedQueryCache(
      authorization: port,
      resolveCurrentAuthority: evidence.resolve,
    );
    await cache.put(key, batch(), grants: [port.ref], context: context(key));
    expect(
      await cache.get(key, grants: [port.ref], context: context(key)),
      isNotNull,
    );
    expect(port.resolveCalls, 4);
    expect(evidence.resolveCalls, 2);
  });

  test(
    'rechecks the original grant after schema and privacy resolution',
    () async {
      final key = scope();
      final port = _CurrentGrantPort(_grant(key));
      final evidence = _CurrentCacheAuthority(key);
      evidence.onResolve = () => port.revoked = true;
      final cache = ScopedQueryCache(
        authorization: port,
        resolveCurrentAuthority: evidence.resolve,
      );
      await expectLater(
        cache.put(key, batch(), grants: [port.ref], context: context(key)),
        throwsStateError,
      );
      expect(port.resolveCalls, 2);
    },
  );

  test('binds grant refs before an awaited authority resolver', () async {
    final key = scope();
    final port = _CurrentGrantPort(_grant(key));
    final evidence = _CurrentCacheAuthority(key);
    final callerRefs = <PermissionGrantRef>[port.ref];
    evidence.onResolve = callerRefs.clear;
    final cache = ScopedQueryCache(
      authorization: port,
      resolveCurrentAuthority: evidence.resolve,
    );
    await cache.put(key, batch(), grants: callerRefs, context: context(key));
    expect(cache.length, 1);
    expect(callerRefs, isEmpty);
    expect(port.resolveCalls, 2);
  });

  test('requires current schema and privacy evidence on every hit', () async {
    final key = scope();
    final port = _CurrentGrantPort(_grant(key));
    final evidence = _CurrentCacheAuthority(key);
    final cache = ScopedQueryCache(
      authorization: port,
      resolveCurrentAuthority: evidence.resolve,
    );
    await cache.put(key, batch(), grants: [port.ref], context: context(key));
    evidence.snapshot = CurrentQueryCacheAuthority(
      session: key.session,
      generation: key.generation,
      databaseId: key.databaseId,
      schemaRevision: 3,
      schemaFingerprint: key.schemaFingerprint,
      privacy: key.privacy,
    );
    await expectLater(
      cache.get(key, grants: [port.ref], context: context(key)),
      throwsStateError,
    );
  });

  test(
    'denies cache access when no current schema/privacy resolver exists',
    () async {
      final key = scope();
      final port = _CurrentGrantPort(_grant(key));
      final cache = ScopedQueryCache(authorization: port);
      await expectLater(
        cache.put(key, batch(), grants: [port.ref], context: context(key)),
        throwsStateError,
      );
    },
  );
}

PermissionGrantSnapshot _grant(
  QueryCacheScope scope, {
  SourceGenerationStamp? generation,
}) {
  final now = DateTime.now().toUtc();
  return PermissionGrantSnapshot(
    ref: PermissionGrantRef('opaque_grant_reference_001'),
    session: const SessionRef('opaque_session_reference_001'),
    generation: generation ?? scope.generation,
    principalId: scope.principalId,
    roleId: scope.roleId,
    scope: RequiredScope(
      schemaVersion: 1,
      resource: const SecurityResource(kind: 'table', id: 't1'),
      operations: const ['query.read'],
    ),
    policyRevision: 4,
    grantRevision: scope.grantRevisions['t1']!,
    checkedAt: now,
    expiresAt: now.add(const Duration(seconds: 20)),
  );
}

final class _CurrentGrantPort implements PermissionAuthorizationPort {
  _CurrentGrantPort(this.snapshot);
  PermissionGrantSnapshot snapshot;
  bool revoked = false;
  int resolveCalls = 0;
  PermissionGrantRef get ref => snapshot.ref;

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'unused', message: 'unused'),
  );

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    resolveCalls++;
    if (revoked) {
      return const EngineResult.failure(
        EngineFailure(code: 'revoked', message: 'revoked'),
      );
    }
    return EngineResult.success(snapshot);
  }
}

final class _CurrentCacheAuthority {
  _CurrentCacheAuthority(QueryCacheScope scope)
    : snapshot = CurrentQueryCacheAuthority(
        session: scope.session,
        generation: scope.generation,
        databaseId: scope.databaseId,
        schemaRevision: scope.schemaRevision,
        schemaFingerprint: scope.schemaFingerprint,
        privacy: scope.privacy,
      );
  CurrentQueryCacheAuthority snapshot;
  int resolveCalls = 0;
  void Function()? onResolve;

  Future<EngineResult<CurrentQueryCacheAuthority>> resolve(
    QueryCacheScope scope,
    OperationContext context,
  ) async {
    resolveCalls++;
    onResolve?.call();
    return EngineResult.success(snapshot);
  }
}
