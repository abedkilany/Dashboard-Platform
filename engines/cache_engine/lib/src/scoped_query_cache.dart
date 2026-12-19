import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Full authorization and data identity for one in-memory query result.
/// Any unknown component is rejected rather than treated as a wildcard.
final class QueryCacheScope {
  QueryCacheScope({
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.sourceId,
    required this.databaseId,
    required this.session,
    required this.profileId,
    required this.incarnationId,
    required this.profileRevision,
    required this.schemaRevision,
    required this.schemaFingerprint,
    required this.privacy,
    required this.purposeId,
    required this.audienceId,
    required this.modelRevision,
    required this.policyRevision,
    required Set<String> requiredTableIds,
    required Map<String, int> grantRevisions,
    required Map<String, int> tablePolicyRevisions,
    required this.canonicalQuery,
    required this.canonicalParameters,
    required this.effectiveFilters,
    required this.mode,
  }) : requiredTableIds = Set<String>.unmodifiable(requiredTableIds),
       grantRevisions = Map<String, int>.unmodifiable(grantRevisions),
       tablePolicyRevisions = Map<String, int>.unmodifiable(tablePolicyRevisions) {
    if ([projectId, principalId, sourceId, databaseId, session.value,
      profileId, incarnationId, schemaFingerprint, purposeId, audienceId,
      canonicalQuery].any((value) => value.isEmpty) || (roleId?.isEmpty ?? false) ||
        profileRevision < 0 || schemaRevision < 0 || schemaFingerprint.isEmpty || modelRevision < 0 ||
        policyRevision < 0 || this.requiredTableIds.isEmpty ||
        this.requiredTableIds.length > 256 ||
        this.requiredTableIds.any((id) => id.isEmpty) ||
        !const {'import', 'directQuery', 'composite'}.contains(mode) ||
        this.grantRevisions.keys.toSet().difference(this.requiredTableIds).isNotEmpty ||
        this.requiredTableIds.difference(this.grantRevisions.keys.toSet()).isNotEmpty ||
        this.grantRevisions.values.any((revision) => revision < 1) ||
        this.tablePolicyRevisions.keys.toSet().difference(this.requiredTableIds).isNotEmpty ||
        this.requiredTableIds.difference(this.tablePolicyRevisions.keys.toSet()).isNotEmpty ||
        this.tablePolicyRevisions.values.any((revision) => revision < 1)) {
      throw ArgumentError('Cache scope is incomplete.');
    }
    validateResolvedGeneration(generation);
    if (privacy.generation != generation || privacy.purposeId != purposeId ||
        privacy.audienceId != audienceId) {
      throw ArgumentError('Cache scope lacks exact privacy provenance.');
    }
    if (utf8.encode(canonicalQuery).length +
            utf8.encode(canonicalParameters).length +
            utf8.encode(effectiveFilters).length > 1024 * 1024) {
      throw ArgumentError('Cache query identity exceeds the bounded frame size.');
    }
  }

  final String projectId, principalId, sourceId, databaseId, profileId, incarnationId;
  final SessionRef session;
  final SourcePrivacyStamp privacy;
  final String purposeId, audienceId;
  final String? roleId;
  final int profileRevision, schemaRevision, modelRevision, policyRevision;
  final String schemaFingerprint;
  final Set<String> requiredTableIds;
  final Map<String, int> grantRevisions;
  final Map<String, int> tablePolicyRevisions;
  final String canonicalQuery, canonicalParameters, effectiveFilters, mode;

  String get identity {
    final parts = <String>[
      projectId, principalId, roleId ?? '', sourceId, databaseId, session.value,
      profileId, incarnationId,
      '$profileRevision', '$schemaRevision', '$modelRevision', '$policyRevision',
      schemaFingerprint, privacy.label.name, '${privacy.policyRevision}',
      '${privacy.labelRevision}', privacy.purposeId, privacy.audienceId,
      privacy.evidenceId,
    ];
    final revisions = grantRevisions.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    parts.addAll(revisions.map((entry) => '${entry.key}:${entry.value}'));
    final policies = tablePolicyRevisions.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    parts.addAll(policies.map((entry) => '${entry.key}:${entry.value}'));
    parts.addAll([canonicalQuery, canonicalParameters, effectiveFilters, mode]);
    return parts.map((part) => '${part.length}:$part').join('|');
  }

  SourceGenerationStamp get generation => SourceGenerationStamp(
    projectId: projectId,
    profileId: profileId,
    incarnationId: incarnationId,
    profileRevision: profileRevision,
    sourceId: sourceId,
  );
}

/// Exact current schema and privacy evidence supplied by a trusted D03
/// resolver. Construction is shape only; each get/put still compares every
/// field with the originally authorized cache scope.
final class CurrentQueryCacheAuthority {
  CurrentQueryCacheAuthority({
    required this.session,
    required this.generation,
    required this.databaseId,
    required this.schemaRevision,
    required this.schemaFingerprint,
    required this.privacy,
  }) {
    validateResolvedGeneration(generation);
    if (session.value.isEmpty || databaseId.isEmpty || schemaRevision < 1 ||
        schemaFingerprint.isEmpty || privacy.generation != generation) {
      throw ArgumentError('Invalid current cache authority.');
    }
  }

  final SessionRef session;
  final SourceGenerationStamp generation;
  final String databaseId;
  final int schemaRevision;
  final String schemaFingerprint;
  final SourcePrivacyStamp privacy;
}

typedef ResolveCurrentQueryCacheAuthority =
    Future<EngineResult<CurrentQueryCacheAuthority>> Function(
      QueryCacheScope scope,
      OperationContext context,
    );

final class ScopedCacheEntry {
  const ScopedCacheEntry({required this.scope, required this.batch,
    required this.expiresAtUtc, required this.byteSize});
  final QueryCacheScope scope;
  final QueryBatch batch;
  final DateTime expiresAtUtc;
  final int byteSize;
}

/// Bounded volatile cache. Authorization is supplied and rechecked by caller.
final class ScopedQueryCache {
  ScopedQueryCache({this.maxEntries = 128, this.maxBytes = 128 * 1024 * 1024,
    this.ttl = const Duration(minutes: 5), this.authorization,
    this.resolveCurrentAuthority}) {
    if (maxEntries < 1 || maxBytes < 1 || ttl <= Duration.zero ||
        ttl > const Duration(minutes: 5)) {
      throw ArgumentError('Cache bounds must be positive.');
    }
  }

  final int maxEntries;
  final int maxBytes;
  final Duration ttl;
  final PermissionAuthorizationPort? authorization;
  final ResolveCurrentQueryCacheAuthority? resolveCurrentAuthority;
  final Map<String, ScopedCacheEntry> _entries = {};
  int _bytes = 0;
  int get bytesUsed => _bytes;

  QueryBatch? _get(QueryCacheScope scope, {DateTime? nowUtc}) {
    final entry = _entries[scope.identity];
    if (entry == null) return null;
    final now = (nowUtc ?? DateTime.now()).toUtc();
    if (!now.isBefore(entry.expiresAtUtc)) {
      _remove(scope.identity);
      return null;
    }
    _entries.remove(scope.identity);
    _entries[scope.identity] = entry;
    return entry.batch;
  }

  void _put(QueryCacheScope scope, QueryBatch batch, {DateTime? nowUtc}) {
    if (batch.partial || batch.continuation != null) {
      throw StateError('Incomplete result pages cannot be cached.');
    }
    final byteSize = _measure(batch);
    if (batch.rows.length > 1000 || byteSize > 2 * 1024 * 1024 ||
        byteSize > maxBytes) {
      throw StateError('Query result exceeds the configured cache byte cap.');
    }
    final now = (nowUtc ?? DateTime.now()).toUtc();
    _remove(scope.identity);
    _entries[scope.identity] = ScopedCacheEntry(
      scope: scope, batch: batch, expiresAtUtc: now.add(ttl), byteSize: byteSize,
    );
    _bytes += byteSize;
    while (_entries.length > maxEntries || _bytes > maxBytes) {
      _remove(_entries.keys.first);
    }
  }

  void invalidateProfile(String projectId, String profileId) {
    _removeWhere((entry) => entry.scope.projectId == projectId &&
      entry.scope.profileId == profileId);
  }

  void invalidatePrincipal(String projectId, String principalId) {
    _removeWhere((entry) => entry.scope.projectId == projectId &&
      entry.scope.principalId == principalId);
  }

  void clear() { _entries.clear(); _bytes = 0; }
  int get length => _entries.length;

  /// Every cache hit resolves exact D02 table grants immediately before
  /// returning data. Callers cannot authorize by passing a boolean.
  Future<QueryBatch?> get(
    QueryCacheScope scope, {
    required List<PermissionGrantRef> grants,
    required OperationContext context,
    DateTime? nowUtc,
  }) async {
    final boundGrants = List<PermissionGrantRef>.unmodifiable(grants);
    await _requireCurrentGrants(scope, boundGrants, context, nowUtc);
    await _requireCurrentSchemaAndPrivacy(scope, boundGrants, context, nowUtc);
    return _get(scope, nowUtc: nowUtc);
  }

  /// Production cache insertion requires the same fresh exact-scope D02
  /// authorization as a lookup. Multi-source entries require one ref per
  /// source and are rejected by this single-source cache scope.
  Future<void> put(
    QueryCacheScope scope,
    QueryBatch batch, {
    required List<PermissionGrantRef> grants,
    required OperationContext context,
    DateTime? nowUtc,
  }) async {
    final boundGrants = List<PermissionGrantRef>.unmodifiable(grants);
    await _requireCurrentGrants(scope, boundGrants, context, nowUtc);
    await _requireCurrentSchemaAndPrivacy(scope, boundGrants, context, nowUtc);
    _put(scope, batch, nowUtc: nowUtc);
  }

  Future<void> _requireCurrentSchemaAndPrivacy(
    QueryCacheScope scope,
    List<PermissionGrantRef> refs,
    OperationContext context,
    DateTime? nowUtc,
  ) async {
    context.checkActive();
    final resolver = resolveCurrentAuthority;
    final authorityContext = _captureContext(context);
    if (resolver == null || !const {'import', 'directQuery'}.contains(scope.mode) ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != scope.sourceId) {
      throw StateError('Current schema and privacy authority is unavailable.');
    }
    final current = await resolver(scope, context);
    context.checkActive();
    _requireContextUnchanged(scope, context, authorityContext);
    if (current is! EngineSuccess<CurrentQueryCacheAuthority>) {
      throw StateError('Current schema and privacy authority is unavailable.');
    }
    final authority = current.value;
    if (authority.session.value != scope.session.value ||
        authority.generation != scope.generation ||
        authority.databaseId != scope.databaseId ||
        authority.schemaRevision != scope.schemaRevision ||
        authority.schemaFingerprint != scope.schemaFingerprint ||
        !_samePrivacy(authority.privacy, scope.privacy)) {
      throw StateError('Current schema and privacy authority is unavailable.');
    }
    context.checkActive();
    _requireContextUnchanged(scope, context, authorityContext);
    // Schema/privacy resolution is asynchronous. Re-resolve the exact grants
    // that authorized the original lookup/insertion before exposing data.
    await _requireCurrentGrants(scope, refs, context, nowUtc);
    _requireContextUnchanged(scope, context, authorityContext);
  }

  bool _samePrivacy(SourcePrivacyStamp left, SourcePrivacyStamp right) =>
      left.generation == right.generation && left.label == right.label &&
      left.policyRevision == right.policyRevision &&
      left.labelRevision == right.labelRevision &&
      left.purposeId == right.purposeId &&
      left.audienceId == right.audienceId &&
      left.evidenceId == right.evidenceId;

  Future<void> _requireCurrentGrants(
    QueryCacheScope scope,
    List<PermissionGrantRef> refs,
    OperationContext context,
    DateTime? nowUtc,
  ) async {
    final port = authorization;
    context.checkActive();
    final sourceScope = List<String>.unmodifiable(context.sourceScope);
    final grantReferences = List<PermissionGrantRef>.unmodifiable(refs);
    if (port == null || context.projectId != scope.projectId ||
        context.principalId != scope.principalId ||
        context.roleId != scope.roleId ||
        context.modelRevision != scope.modelRevision ||
        sourceScope.length != 1 || sourceScope.single != scope.sourceId ||
        grantReferences.length != scope.requiredTableIds.length ||
        !const {'import', 'directQuery'}.contains(scope.mode)) {
      throw StateError('Current query authorization is unavailable.');
    }
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final seenTables = <String>{};
    final authorityContext = _captureContext(context);
    for (final ref in grantReferences) {
      context.checkActive();
      final result = await port.resolveCurrentGrant(ref, context);
      context.checkActive();
      _requireContextUnchanged(scope, context, authorityContext);
      if (result is! EngineSuccess<PermissionGrantSnapshot>) {
        throw StateError('Current query authorization is unavailable.');
      }
      final grant = result.value;
      final tableId = grant.scope.resource.id;
      final operation = scope.mode == 'import'
          ? ReadPermissionOperations.importRead
          : ReadPermissionOperations.queryRead;
      if (grant.ref.value != ref.value ||
          grant.session.value != scope.session.value ||
          grant.generation != scope.generation ||
          grant.principalId != scope.principalId ||
          grant.roleId != scope.roleId ||
          grant.scope.resource.kind != ReadPermissionOperations.tableResource ||
          !scope.requiredTableIds.contains(tableId) || !seenTables.add(tableId) ||
          grant.policyRevision != scope.tablePolicyRevisions[tableId] ||
          grant.grantRevision != scope.grantRevisions[tableId] ||
          !grant.expiresAt.isAfter(now) ||
          grant.scope.operations.length != 1 ||
          grant.scope.operations.single != operation) {
        throw StateError('Current query authorization is unavailable.');
      }
    }
    if (seenTables.length != scope.requiredTableIds.length) {
      throw StateError('Current query authorization is unavailable.');
    }
    context.checkActive();
    _requireContextUnchanged(scope, context, authorityContext);
  }

  _CacheAuthorityContext _captureContext(OperationContext context) =>
      _CacheAuthorityContext(
        projectId: context.projectId,
        principalId: context.principalId,
        roleId: context.roleId,
        modelRevision: context.modelRevision,
        sourceScope: List<String>.unmodifiable(context.sourceScope),
      );

  void _requireContextUnchanged(
    QueryCacheScope scope,
    OperationContext context,
    _CacheAuthorityContext before,
  ) {
    if (context.projectId != before.projectId ||
        context.principalId != before.principalId ||
        context.roleId != before.roleId ||
        context.modelRevision != before.modelRevision ||
        context.sourceScope.length != before.sourceScope.length ||
        context.sourceScope.asMap().entries.any(
          (entry) => entry.value != before.sourceScope[entry.key],
        ) ||
        context.projectId != scope.projectId ||
        context.principalId != scope.principalId ||
        context.roleId != scope.roleId ||
        context.modelRevision != scope.modelRevision ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != scope.sourceId) {
      throw StateError('Current query authorization is unavailable.');
    }
  }

  int _measure(QueryBatch batch) {
    if (batch.columns.isEmpty || batch.columns.length > 256 ||
        batch.rows.length > 1000) {
      throw StateError('Cannot cache a result with an invalid bounded shape.');
    }
    var bytes = 64;
    for (final column in batch.columns) {
      bytes += 32 + utf8.encode(column.id).length + utf8.encode(column.name).length +
          utf8.encode(column.logicalType).length;
    }
    for (final row in batch.rows) {
      if (row.length != batch.columns.length) {
        throw StateError('Cannot cache a result with an invalid row shape.');
      }
      bytes += 16;
      for (final value in row) {
        bytes += switch (value) {
          NullValue() => 1,
          BooleanValue() => 2,
          IntegerValue(:final value) => 16 + value.toString().length,
          DecimalValue(:final value) => 16 + utf8.encode(value).length,
          TextValue(:final value) => 16 + utf8.encode(value).length,
          DateTimeValue(:final value) => 16 + value.toUtc().toIso8601String().length,
          BinaryValue(:final value) => 16 + value.length,
        };
      }
    }
    for (final warning in batch.warnings) {
      bytes += 8 + utf8.encode(warning).length;
    }
    return bytes;
  }

  void _remove(String key) {
    final entry = _entries.remove(key);
    if (entry != null) _bytes -= entry.byteSize;
  }

  void _removeWhere(bool Function(ScopedCacheEntry) predicate) {
    for (final key in _entries.keys.toList()) {
      if (predicate(_entries[key]!)) _remove(key);
    }
  }
}

final class _CacheAuthorityContext {
  const _CacheAuthorityContext({
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.sourceScope,
  });

  final String? projectId;
  final String? principalId;
  final String? roleId;
  final int? modelRevision;
  final List<String> sourceScope;
}
