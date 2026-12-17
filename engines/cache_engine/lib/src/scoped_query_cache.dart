import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Full authorization and data identity for one in-memory query result.
/// Any unknown component is rejected rather than treated as a wildcard.
final class QueryCacheScope {
  QueryCacheScope({
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.sourceId,
    required this.profileId,
    required this.incarnationId,
    required this.profileRevision,
    required this.schemaRevision,
    required this.modelRevision,
    required this.policyRevision,
    required this.canonicalQuery,
    required this.canonicalParameters,
    required this.effectiveFilters,
    required this.mode,
  }) {
    if ([projectId, principalId, sourceId, profileId, incarnationId,
      canonicalQuery].any((value) => value.isEmpty) || (roleId?.isEmpty ?? false) ||
        profileRevision < 0 || schemaRevision < 0 || modelRevision < 0 ||
        policyRevision < 0) {
      throw ArgumentError('Cache scope is incomplete.');
    }
  }

  final String projectId, principalId, sourceId, profileId, incarnationId;
  final String? roleId;
  final int profileRevision, schemaRevision, modelRevision, policyRevision;
  final String canonicalQuery, canonicalParameters, effectiveFilters, mode;

  String get identity => [
    projectId, principalId, roleId ?? '', sourceId, profileId, incarnationId,
    '$profileRevision', '$schemaRevision', '$modelRevision', '$policyRevision',
    canonicalQuery, canonicalParameters, effectiveFilters, mode,
  ].map((part) => '${part.length}:$part').join('|');

  SourceGenerationStamp get generation => SourceGenerationStamp(
    projectId: projectId,
    profileId: profileId,
    incarnationId: incarnationId,
    profileRevision: profileRevision,
    sourceId: sourceId,
  );
}

final class ScopedCacheEntry {
  const ScopedCacheEntry({required this.scope, required this.batch,
    required this.expiresAtUtc});
  final QueryCacheScope scope;
  final QueryBatch batch;
  final DateTime expiresAtUtc;
}

/// Bounded volatile cache. Authorization is supplied and rechecked by caller.
final class ScopedQueryCache {
  ScopedQueryCache({this.maxEntries = 128, this.ttl = const Duration(minutes: 5)}) {
    if (maxEntries < 1 || ttl <= Duration.zero) {
      throw ArgumentError('Cache bounds must be positive.');
    }
  }

  final int maxEntries;
  final Duration ttl;
  final Map<String, ScopedCacheEntry> _entries = {};

  QueryBatch? get(QueryCacheScope scope, {
    required bool grantActive,
    required SourceGenerationStamp currentGeneration,
    DateTime? nowUtc,
  }) {
    if (!grantActive || currentGeneration != scope.generation) {
      _entries.remove(scope.identity);
      return null;
    }
    final entry = _entries[scope.identity];
    if (entry == null) return null;
    final now = (nowUtc ?? DateTime.now()).toUtc();
    if (!now.isBefore(entry.expiresAtUtc) || entry.scope.generation != currentGeneration) {
      _entries.remove(scope.identity);
      return null;
    }
    return entry.batch;
  }

  void put(QueryCacheScope scope, QueryBatch batch, {
    required bool grantActive,
    required SourceGenerationStamp currentGeneration,
    DateTime? nowUtc,
  }) {
    if (!grantActive || currentGeneration != scope.generation) {
      throw StateError('Cannot cache a result outside its current authorized generation.');
    }
    final now = (nowUtc ?? DateTime.now()).toUtc();
    _entries[scope.identity] = ScopedCacheEntry(
      scope: scope, batch: batch, expiresAtUtc: now.add(ttl),
    );
    while (_entries.length > maxEntries) _entries.remove(_entries.keys.first);
  }

  void invalidateProfile(String projectId, String profileId) {
    _entries.removeWhere((_, entry) => entry.scope.projectId == projectId &&
      entry.scope.profileId == profileId);
  }

  void invalidatePrincipal(String projectId, String principalId) {
    _entries.removeWhere((_, entry) => entry.scope.projectId == projectId &&
      entry.scope.principalId == principalId);
  }

  void clear() => _entries.clear();
  int get length => _entries.length;
}
