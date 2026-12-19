import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';

/// Private catalog-preview metadata stored with the opaque plan reference.
final class RegisteredCatalogPreview {
  const RegisteredCatalogPreview({
    required this.canonicalPlan,
    required this.session,
    required this.generation,
    required this.databaseId,
    required this.tableId,
    required this.projection,
    required this.page,
    required this.authority,
    required this.expiresAt,
  });

  final QueryPlan canonicalPlan;
  final SessionRef session;
  final SourceGenerationStamp generation;
  final DatabaseId databaseId;
  final TableId tableId;
  final List<String> projection;
  final PageRequest page;
  final CurrentQueryAuthority authority;
  final DateTime expiresAt;
}

/// Reauthorizes a preview against its original source/database/table grant
/// references, including current schema and privacy evidence.
final class RegisteredCatalogPreviews {
  RegisteredCatalogPreviews({required this.authorityResolver, this.maxEntries = 128}) {
    if (maxEntries < 1) throw ArgumentError('Preview registry bound must be positive.');
  }

  final CurrentQueryAuthorityResolver authorityResolver;
  final int maxEntries;
  final Random _random = Random.secure();
  final Map<String, RegisteredCatalogPreview> _entries = {};

  Future<EngineResult<AuthorizedPlan>> issueCatalogPreview({
    required QueryPlan canonicalPlan,
    required SessionRef session,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required TableId tableId,
    required List<String> projection,
    required PageRequest page,
    required CurrentQueryAuthority authority,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      final source = generation.sourceId;
      final scope = List<String>.unmodifiable(context.sourceScope);
      final projectId = context.projectId;
      final principalId = context.principalId;
      final roleId = context.roleId;
      final modelRevision = context.modelRevision;
      if (source == null || source.isEmpty || scope.length != 1 || scope.single != source ||
          generation.projectId != context.projectId || context.projectId == null ||
          context.principalId == null || context.modelRevision == null ||
          authority.session.value != session.value || authority.generation != generation ||
          !_validCanonicalPreview(canonicalPlan, generation, databaseId, tableId,
              projection, page, authority.schema, context) ||
          !_hasExactPreviewGrants(authority, generation, databaseId, tableId)) {
        return _denied('preview.issuance_denied');
      }
      final checked = await _reauthorize(
        session: session, generation: generation, databaseId: databaseId,
        tableId: tableId, authority: authority, context: context,
      );
      if (checked is! EngineSuccess<CurrentQueryAuthority> ||
          !_sameAuthority(authority, checked.value) ||
          !_sameStrings(scope, context.sourceScope) ||
          context.projectId != projectId || context.principalId != principalId ||
          context.roleId != roleId || context.modelRevision != modelRevision) {
        return _denied('preview.current_authority_unavailable');
      }
      _entries.removeWhere((_, entry) => !entry.expiresAt.isAfter(DateTime.now().toUtc()));
      if (_entries.length >= maxEntries) return _denied('preview.registry_capacity');
      final expiresAt = _expiry(context, authority.grants);
      if (!expiresAt.isAfter(DateTime.now().toUtc())) return _denied('preview.expired');
      String token;
      do {
        token = _newToken();
      } while (_entries.containsKey(token));
      _entries[token] = RegisteredCatalogPreview(
        canonicalPlan: _snapshotPlan(canonicalPlan),
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableId: tableId,
        projection: List<String>.unmodifiable(projection),
        page: PageRequest(limit: page.limit, cursor: page.cursor),
        authority: authority,
        expiresAt: expiresAt,
      );
      return EngineResult.success(AuthorizedPlan(
        schemaVersion: 2,
        fields: {'authorizationRef': token},
      ));
    } on Object {
      return _denied('preview.issuance_denied');
    }
  }

  Future<EngineResult<RegisteredCatalogPreview>> resolveCurrentPreview(
    AuthorizedPlan plan,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final token = _token(plan);
      if (token == null) return _denied('preview.reference_unavailable');
      final stored = _entries[token];
      if (stored == null || !_matchesContext(stored, context) ||
          !stored.expiresAt.isAfter(DateTime.now().toUtc())) {
        return _denied('preview.reference_unavailable');
      }
      final current = await _reauthorize(
        session: stored.session, generation: stored.generation,
        databaseId: stored.databaseId, tableId: stored.tableId,
        authority: stored.authority, context: context,
      );
      if (!identical(_entries[token], stored)) return _denied('preview.reference_unavailable');
      context.checkActive();
      if (current is! EngineSuccess<CurrentQueryAuthority> ||
          !_sameAuthority(stored.authority, current.value) ||
          !_matchesContext(stored, context)) {
        _entries.remove(token);
        return _denied('preview.current_authority_unavailable');
      }
      return EngineResult.success(stored);
    } on Object {
      return _denied('preview.reference_unavailable');
    }
  }

  Future<EngineResult<CurrentQueryAuthority>> _reauthorize({
    required SessionRef session,
    required SourceGenerationStamp generation,
    required String databaseId,
    required String tableId,
    required CurrentQueryAuthority authority,
    required OperationContext context,
  }) => authorityResolver.authorizeAndResolve(
    session: session,
    generation: generation,
    databaseId: databaseId,
    tableIds: <String>[tableId],
    scopes: <RequiredScope>[
      RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(kind: ReadPermissionOperations.sourceResource,
            id: generation.sourceId!),
        operations: const <String>[ReadPermissionOperations.catalogRead],
      ),
      RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(kind: ReadPermissionOperations.databaseResource,
            id: databaseId),
        operations: const <String>[ReadPermissionOperations.catalogRead],
      ),
      RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(kind: ReadPermissionOperations.tableResource,
            id: tableId),
        operations: const <String>[ReadPermissionOperations.previewRead],
      ),
    ],
    expectedGrants: authority.grants,
    context: context,
  );

  bool _validCanonicalPreview(
    QueryPlan plan, SourceGenerationStamp generation, String databaseId,
    String tableId, List<String> projection, PageRequest page,
    SchemaSnapshot schema, OperationContext context,
  ) {
    if (projection.isEmpty || projection.toSet().length != projection.length ||
        page.limit < 1 || page.limit > 1000 || page.cursor != null ||
        schema.schemaVersion != 2 || schema.sourceId != generation.sourceId ||
        schema.databaseId != databaseId || schema.revision < 1 ||
        schema.fingerprint.isEmpty || schema.nextCursor != null ||
        schema.tables.length != 1 || schema.tables.single.id != tableId ||
        projection.any((id) => !schema.tables.single.columns.any((column) => column.id == id)) ||
        plan.sourceScopes.length != 1 || plan.sourceScopes.single != generation.sourceId ||
        plan.revision != context.modelRevision || plan.limit != page.limit ||
        plan.securityScope.principalId != context.principalId ||
        plan.securityScope.roleId != context.roleId ||
        !_sameStrings(plan.projection, projection) || plan.parameterValues.isNotEmpty ||
        plan.filters.isNotEmpty || plan.aggregates.isNotEmpty || plan.order.isNotEmpty) {
      return false;
    }
    final ast = plan.ast.fields;
    if (plan.ast.schemaVersion != 2 || ast.length != 3 || ast['op'] != 'project' ||
        ast['columns'] is! List ||
        !_sameStrings((ast['columns'] as List).whereType<String>().toList(), projection)) {
      return false;
    }
    final input = ast['input'];
    return input is Map<String, Object?> && input.length == 2 &&
        input['op'] == 'scan' && input['tableId'] == tableId;
  }

  bool _hasExactPreviewGrants(CurrentQueryAuthority authority,
      SourceGenerationStamp generation, String databaseId, String tableId) {
    final grants = authority.grants;
    bool has(String kind, String id, String op) => grants.any((grant) =>
      grant.scope.resource.kind == kind && grant.scope.resource.id == id &&
      grant.scope.operations.length == 1 && grant.scope.operations.single == op);
    return grants.length == 3 &&
      has(ReadPermissionOperations.sourceResource, generation.sourceId!,
          ReadPermissionOperations.catalogRead) &&
      has(ReadPermissionOperations.databaseResource, databaseId,
          ReadPermissionOperations.catalogRead) &&
      has(ReadPermissionOperations.tableResource, tableId,
          ReadPermissionOperations.previewRead);
  }

  bool _sameAuthority(CurrentQueryAuthority left, CurrentQueryAuthority right) =>
    left.session.value == right.session.value && left.generation == right.generation &&
    left.schema.sourceId == right.schema.sourceId &&
    left.schema.databaseId == right.schema.databaseId &&
    left.schema.revision == right.schema.revision &&
    left.schema.fingerprint == right.schema.fingerprint &&
    left.privacy.generation == right.privacy.generation &&
    left.privacy.policyRevision == right.privacy.policyRevision &&
    left.privacy.labelRevision == right.privacy.labelRevision &&
    left.privacy.purposeId == right.privacy.purposeId &&
    left.privacy.audienceId == right.privacy.audienceId &&
    left.privacy.evidenceId == right.privacy.evidenceId &&
    left.grants.length == right.grants.length &&
    List<bool>.generate(left.grants.length, (i) =>
      left.grants[i].ref.value == right.grants[i].ref.value &&
      left.grants[i].grantRevision == right.grants[i].grantRevision &&
      left.grants[i].policyRevision == right.grants[i].policyRevision &&
      left.grants[i].expiresAt == right.grants[i].expiresAt).every((same) => same);

  bool _matchesContext(RegisteredCatalogPreview preview, OperationContext context) =>
      context.projectId == preview.generation.projectId &&
      context.principalId == preview.canonicalPlan.securityScope.principalId &&
      context.roleId == preview.canonicalPlan.securityScope.roleId &&
      context.modelRevision == preview.canonicalPlan.revision &&
      context.sourceScope.length == 1 &&
      context.sourceScope.single == preview.generation.sourceId;

  bool _sameStrings(List<String> left, List<String> right) => left.length == right.length &&
      List<bool>.generate(left.length, (i) => left[i] == right[i]).every((v) => v);

  QueryPlan _snapshotPlan(QueryPlan plan) => QueryPlan(
    sourceScopes: plan.sourceScopes,
    ast: RelationalQueryAst(schemaVersion: plan.ast.schemaVersion,
        fields: _snapshotMap(plan.ast.fields)),
    parameterValues: plan.parameterValues,
    projection: plan.projection,
    filters: [for (final f in plan.filters)
      QueryPredicate(schemaVersion: f.schemaVersion, fields: _snapshotMap(f.fields))],
    aggregates: [for (final a in plan.aggregates)
      QueryAggregate(schemaVersion: a.schemaVersion, fields: _snapshotMap(a.fields))],
    order: plan.order,
    limit: plan.limit,
    securityScope: SecurityScope(principalId: plan.securityScope.principalId,
        roleId: plan.securityScope.roleId),
    revision: plan.revision,
  );

  Map<String, Object?> _snapshotMap(Map<String, Object?> value) =>
      Map<String, Object?>.unmodifiable({for (final entry in value.entries)
        entry.key: _snapshot(entry.value)});

  Object? _snapshot(Object? value) {
    if (value is Map<String, Object?>) return _snapshotMap(value);
    if (value is Map) return Map<Object?, Object?>.unmodifiable({
      for (final entry in value.entries) _snapshot(entry.key): _snapshot(entry.value),
    });
    if (value is List) return List<Object?>.unmodifiable(value.map(_snapshot));
    return value;
  }

  DateTime _expiry(OperationContext context, List<PermissionGrantSnapshot> grants) {
    var result = DateTime.now().toUtc().add(const Duration(seconds: 30));
    if (context.deadlineUtc.isBefore(result)) result = context.deadlineUtc;
    for (final grant in grants) {
      if (grant.expiresAt.isBefore(result)) result = grant.expiresAt;
    }
    return result;
  }

  String? _token(AuthorizedPlan plan) {
    if (plan.schemaVersion != 2 || plan.fields.length != 1) return null;
    final token = plan.fields['authorizationRef'];
    return token is String && token.length == 43 ? token : null;
  }

  String _newToken() => base64UrlEncode(List<int>.generate(32,
      (_) => _random.nextInt(256))).replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(code: code, message: 'Current catalog preview authority is unavailable.'),
  );
}
