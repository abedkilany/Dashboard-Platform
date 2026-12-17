import 'package:dashboard_cache_engine/src/scoped_query_cache.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  QueryCacheScope scope({String incarnation = 'inc-1', String principal = 'u1', String? roleId = 'analyst'}) =>
      QueryCacheScope(projectId: 'p1', principalId: principal, roleId: roleId,
        sourceId: 's1', profileId: 'profile', incarnationId: incarnation,
        profileRevision: 1, schemaRevision: 2, modelRevision: 3,
        policyRevision: 4, canonicalQuery: 'q', canonicalParameters: '[]',
        effectiveFilters: '{}', mode: 'directQuery');
  SourceGenerationStamp generation(QueryCacheScope value) => value.generation;
  QueryBatch batch() => QueryBatch(columns: const [], rows: const [], partial: false);

  test('misses after grant revocation', () {
    final cache = ScopedQueryCache();
    final key = scope();
    final now = DateTime.utc(2026, 1, 1);
    cache.put(key, batch(), grantActive: true,
      currentGeneration: generation(key), nowUtc: now);
    expect(cache.get(key, grantActive: false,
      currentGeneration: generation(key), nowUtc: now), isNull);
  });

  test('profile recreation with same id has a distinct incarnation', () {
    final cache = ScopedQueryCache();
    final old = scope();
    final recreated = scope(incarnation: 'inc-2');
    cache.put(old, batch(), grantActive: true, currentGeneration: generation(old));
    expect(cache.get(recreated, grantActive: true,
      currentGeneration: generation(recreated)), isNull);
  });

  test('rejects stale generation after provider I/O', () {
    final cache = ScopedQueryCache();
    final old = scope();
    final current = SourceGenerationStamp(projectId: 'p1', profileId: 'profile',
      incarnationId: 'inc-1', profileRevision: 2, sourceId: 's1');
    expect(() => cache.put(old, batch(), grantActive: true,
      currentGeneration: current), throwsStateError);
  });

  test('separates principals', () {
    final cache = ScopedQueryCache();
    final one = scope();
    final other = scope(principal: 'u2');
    cache.put(one, batch(), grantActive: true, currentGeneration: generation(one));
    expect(cache.get(other, grantActive: true,
      currentGeneration: generation(other)), isNull);
  });

  test('rejects empty role identity instead of aliasing it with no role', () {
    expect(() => scope(roleId: ''), throwsArgumentError);
  });

}
