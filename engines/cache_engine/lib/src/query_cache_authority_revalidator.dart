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
       tablePolicyRevisions = Map<String, int>.unmodifiable(
         tablePolicyRevisions,
       ) {
    if ([
          projectId,
          principalId,
          sourceId,
          databaseId,
          session.value,
          profileId,
          incarnationId,
          schemaFingerprint,
          purposeId,
          audienceId,
          canonicalQuery,
        ].any((value) => value.isEmpty) ||
        (roleId?.isEmpty ?? false) ||
        profileRevision < 0 ||
        schemaRevision < 0 ||
        schemaFingerprint.isEmpty ||
        modelRevision < 0 ||
        policyRevision < 0 ||
        this.requiredTableIds.isEmpty ||
        this.requiredTableIds.length > 256 ||
        this.requiredTableIds.any((id) => id.isEmpty) ||
        !const {'import', 'directQuery', 'composite'}.contains(mode) ||
        this.grantRevisions.keys
            .toSet()
            .difference(this.requiredTableIds)
            .isNotEmpty ||
        this.requiredTableIds
            .difference(this.grantRevisions.keys.toSet())
            .isNotEmpty ||
        this.grantRevisions.values.any((revision) => revision < 1) ||
        this.tablePolicyRevisions.keys
            .toSet()
            .difference(this.requiredTableIds)
            .isNotEmpty ||
        this.requiredTableIds
            .difference(this.tablePolicyRevisions.keys.toSet())
            .isNotEmpty ||
        this.tablePolicyRevisions.values.any((revision) => revision < 1)) {
      throw ArgumentError('Cache scope is incomplete.');
    }
    validateResolvedGeneration(generation);
    if (privacy.generation != generation ||
        privacy.purposeId != purposeId ||
        privacy.audienceId != audienceId)
      throw ArgumentError('Cache scope lacks exact privacy provenance.');
    if (utf8.encode(canonicalQuery).length +
            utf8.encode(canonicalParameters).length +
            utf8.encode(effectiveFilters).length >
        1024 * 1024) {
      throw ArgumentError(
        'Cache query identity exceeds the bounded frame size.',
      );
    }
  }

  final String projectId,
      principalId,
      sourceId,
      databaseId,
      profileId,
      incarnationId;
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
      projectId,
      principalId,
      roleId ?? '',
      sourceId,
      databaseId,
      session.value,
      profileId,
      incarnationId,
      '$profileRevision',
      '$schemaRevision',
      '$modelRevision',
      '$policyRevision',
      schemaFingerprint,
      privacy.label.name,
      '${privacy.policyRevision}',
      '${privacy.labelRevision}',
      privacy.purposeId,
      privacy.audienceId,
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
    if (session.value.isEmpty ||
        databaseId.isEmpty ||
        schemaRevision < 1 ||
        schemaFingerprint.isEmpty ||
        privacy.generation != generation) {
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

/// Revalidates the original grant refs after asynchronous schema/privacy reads.
final class CurrentQueryCacheAuthorityVerifier {
  const CurrentQueryCacheAuthorityVerifier({
    required this.authorization,
    required this.resolveCurrentAuthority,
  });
  final PermissionAuthorizationPort? authorization;
  final ResolveCurrentQueryCacheAuthority? resolveCurrentAuthority;

  Future<void> reauthorize(
    QueryCacheScope scope,
    List<PermissionGrantRef> refs,
    OperationContext context,
    DateTime? nowUtc,
  ) async {
    final initial = _capture(context);
    await _requireGrants(scope, refs, context, nowUtc, initial);
    context.checkActive();
    final resolver = resolveCurrentAuthority;
    if (resolver == null ||
        !const {'import', 'directQuery'}.contains(scope.mode) ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != scope.sourceId) {
      throw StateError('Current schema and privacy authority is unavailable.');
    }
    final current = await resolver(scope, context);
    context.checkActive();
    _requireUnchanged(scope, context, initial);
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
    _requireUnchanged(scope, context, initial);
    await _requireGrants(scope, refs, context, nowUtc, initial);
    _requireUnchanged(scope, context, initial);
  }

  Future<void> _requireGrants(
    QueryCacheScope scope,
    List<PermissionGrantRef> refs,
    OperationContext context,
    DateTime? nowUtc,
    _AuthorityContext before,
  ) async {
    final port = authorization;
    context.checkActive();
    if (port == null ||
        refs.length != scope.requiredTableIds.length ||
        !const {'import', 'directQuery'}.contains(scope.mode)) {
      throw StateError('Current query authorization is unavailable.');
    }
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final operation = scope.mode == 'import'
        ? ReadPermissionOperations.importRead
        : ReadPermissionOperations.queryRead;
    final seen = <String>{};
    for (final ref in refs) {
      context.checkActive();
      final result = await port.resolveCurrentGrant(ref, context);
      context.checkActive();
      _requireUnchanged(scope, context, before);
      if (result is! EngineSuccess<PermissionGrantSnapshot>)
        throw StateError('Current query authorization is unavailable.');
      final grant = result.value;
      final tableId = grant.scope.resource.id;
      if (grant.ref.value != ref.value ||
          grant.session.value != scope.session.value ||
          grant.generation != scope.generation ||
          grant.principalId != scope.principalId ||
          grant.roleId != scope.roleId ||
          grant.scope.resource.kind != ReadPermissionOperations.tableResource ||
          !scope.requiredTableIds.contains(tableId) ||
          !seen.add(tableId) ||
          grant.policyRevision != scope.tablePolicyRevisions[tableId] ||
          grant.grantRevision != scope.grantRevisions[tableId] ||
          !grant.expiresAt.isAfter(now) ||
          grant.scope.operations.length != 1 ||
          grant.scope.operations.single != operation) {
        throw StateError('Current query authorization is unavailable.');
      }
    }
    if (seen.length != scope.requiredTableIds.length)
      throw StateError('Current query authorization is unavailable.');
    context.checkActive();
    _requireUnchanged(scope, context, before);
  }

  _AuthorityContext _capture(OperationContext context) => _AuthorityContext(
    context.projectId,
    context.principalId,
    context.roleId,
    context.modelRevision,
    List<String>.unmodifiable(context.sourceScope),
  );

  void _requireUnchanged(
    QueryCacheScope scope,
    OperationContext context,
    _AuthorityContext before,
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

  bool _samePrivacy(SourcePrivacyStamp a, SourcePrivacyStamp b) =>
      a.generation == b.generation &&
      a.label == b.label &&
      a.policyRevision == b.policyRevision &&
      a.labelRevision == b.labelRevision &&
      a.purposeId == b.purposeId &&
      a.audienceId == b.audienceId &&
      a.evidenceId == b.evidenceId;
}

final class _AuthorityContext {
  const _AuthorityContext(
    this.projectId,
    this.principalId,
    this.roleId,
    this.modelRevision,
    this.sourceScope,
  );
  final String? projectId, principalId, roleId;
  final int? modelRevision;
  final List<String> sourceScope;
}
