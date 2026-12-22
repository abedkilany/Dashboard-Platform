import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';
import 'query_plan_snapshot.dart';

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
    required this.executionId,
    required this.pageOrdinal,
    required this.requestedCursor,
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
  final String executionId;
  final int pageOrdinal;

  /// The app-issued cursor passed to this request. `page.cursor` is the
  /// provider cursor and never crosses the app boundary.
  final String? requestedCursor;
}

/// Provider request details recovered from an opaque, current-authority plan.
final class RegisteredCatalogPreviewPage {
  const RegisteredCatalogPreviewPage({
    required this.page,
    required this.executionId,
    required this.pageOrdinal,
    required this.requestedCursor,
    required this.expiresAt,
  });
  final PageRequest page;
  final String executionId;
  final int pageOrdinal;
  final String? requestedCursor;
  final DateTime expiresAt;
}

final class _PreviewContinuation {
  const _PreviewContinuation({
    required this.providerCursor,
    required this.executionId,
    required this.pageOrdinal,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.sourceId,
    required this.session,
    required this.generation,
    required this.databaseId,
    required this.tableId,
    required this.projection,
    required this.limit,
    required this.plan,
    required this.authority,
    required this.expiresAt,
  });
  final String providerCursor;
  final String executionId;
  final int pageOrdinal;
  final String projectId;
  final String principalId;
  final String? roleId;
  final String sourceId;
  final SessionRef session;
  final SourceGenerationStamp generation;
  final DatabaseId databaseId;
  final TableId tableId;
  final List<String> projection;
  final int limit;
  final QueryPlan plan;
  final CurrentQueryAuthority authority;
  final DateTime expiresAt;
}

/// Reauthorizes a preview against its original source/database/table grant
/// references, including current schema and privacy evidence.
final class RegisteredCatalogPreviews {
  RegisteredCatalogPreviews({
    required this.authorityResolver,
    this.maxEntries = 128,
  }) {
    if (maxEntries < 1)
      throw ArgumentError('Preview registry bound must be positive.');
  }

  final CurrentQueryAuthorityResolver authorityResolver;
  final int maxEntries;
  final Random _random = Random.secure();
  final Map<String, RegisteredCatalogPreview> _entries = {};
  final Map<String, _PreviewContinuation> _continuations = {};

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
      if (source == null ||
          source.isEmpty ||
          scope.length != 1 ||
          scope.single != source ||
          generation.projectId != context.projectId ||
          context.projectId == null ||
          context.principalId == null ||
          context.modelRevision == null ||
          authority.session.value != session.value ||
          authority.generation != generation ||
          !_validCanonicalPreview(
            canonicalPlan,
            generation,
            databaseId,
            tableId,
            projection,
            PageRequest(limit: page.limit),
            authority.schema,
            context,
          ) ||
          !_hasExactPreviewGrants(authority, generation, databaseId, tableId)) {
        return _denied('preview.issuance_denied');
      }
      final checked = await _reauthorize(
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableId: tableId,
        authority: authority,
        context: context,
      );
      if (checked is! EngineSuccess<CurrentQueryAuthority> ||
          !_sameAuthority(authority, checked.value) ||
          !_sameStrings(scope, context.sourceScope) ||
          context.projectId != projectId ||
          context.principalId != principalId ||
          context.roleId != roleId ||
          context.modelRevision != modelRevision) {
        return _denied('preview.current_authority_unavailable');
      }
      _continuations.removeWhere(
        (_, entry) => !entry.expiresAt.isAfter(DateTime.now().toUtc()),
      );
      final publicCursor = page.cursor;
      final continuation = publicCursor == null
          ? null
          : _continuations[publicCursor];
      if ((publicCursor == null) != (continuation == null) ||
          (continuation != null &&
              !_matchesContinuation(
                continuation,
                canonicalPlan: canonicalPlan,
                session: session,
                generation: generation,
                databaseId: databaseId,
                tableId: tableId,
                projection: projection,
                limit: page.limit,
                publicCursor: publicCursor!,
                authority: authority,
                context: context,
              ))) {
        return _denied('preview.continuation_unavailable');
      }
      _entries.removeWhere(
        (_, entry) => !entry.expiresAt.isAfter(DateTime.now().toUtc()),
      );
      if (_entries.length >= maxEntries)
        return _denied('preview.registry_capacity');
      var expiresAt = _expiry(context, authority.grants);
      if (continuation != null && continuation.expiresAt.isBefore(expiresAt)) {
        expiresAt = continuation.expiresAt;
      }
      if (!expiresAt.isAfter(DateTime.now().toUtc()))
        return _denied('preview.expired');
      String token;
      do {
        token = _newToken();
      } while (_entries.containsKey(token));
      if (continuation != null &&
          !identical(_continuations[publicCursor!], continuation)) {
        return _denied('preview.continuation_replayed');
      }
      if (continuation != null) _continuations.remove(publicCursor);
      _entries[token] = RegisteredCatalogPreview(
        canonicalPlan: _snapshotPlan(canonicalPlan),
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableId: tableId,
        projection: List<String>.unmodifiable(projection),
        page: PageRequest(
          limit: page.limit,
          cursor: continuation?.providerCursor,
        ),
        authority: authority,
        expiresAt: expiresAt,
        executionId: continuation?.executionId ?? _newToken(),
        pageOrdinal: continuation?.pageOrdinal ?? 0,
        requestedCursor: publicCursor,
      );
      return EngineResult.success(
        AuthorizedPlan(schemaVersion: 2, fields: {'authorizationRef': token}),
      );
    } on Object {
      return _denied('preview.issuance_denied');
    }
  }

  /// Rechecks and consumes the registered page binding used by one provider
  /// call. The provider cursor is only returned to the trusted executor.
  Future<EngineResult<RegisteredCatalogPreviewPage>> resolveExecutionPage(
    AuthorizedPlan plan,
    OperationContext context,
  ) async {
    final current = await resolveCurrentPreview(plan, context);
    if (current is! EngineSuccess<RegisteredCatalogPreview>) {
      return EngineResult<RegisteredCatalogPreviewPage>.failure(
        (current as EngineFailed<RegisteredCatalogPreview>).failure,
      );
    }
    final preview = current.value;
    return EngineResult.success(
      RegisteredCatalogPreviewPage(
        page: preview.page,
        executionId: preview.executionId,
        pageOrdinal: preview.pageOrdinal,
        requestedCursor: preview.requestedCursor,
        expiresAt: preview.expiresAt,
      ),
    );
  }

  /// Returns a fresh, single-use app cursor for the next provider page.
  Future<EngineResult<String>> registerContinuation({
    required AuthorizedPlan plan,
    required String providerCursor,
    required OperationContext context,
  }) async {
    final resolved = await resolveCurrentPreview(plan, context);
    if (resolved is! EngineSuccess<RegisteredCatalogPreview>) {
      return EngineResult<String>.failure(
        (resolved as EngineFailed<RegisteredCatalogPreview>).failure,
      );
    }
    if (!_validProviderCursor(providerCursor) ||
        resolved.value.pageOrdinal >= 255) {
      return _denied('preview.continuation_invalid');
    }
    final preview = resolved.value;
    final now = DateTime.now().toUtc();
    _continuations.removeWhere((_, entry) => !entry.expiresAt.isAfter(now));
    if (_continuations.length >= maxEntries) {
      return _denied('preview.continuation_capacity');
    }
    String token;
    do {
      token = _newToken();
    } while (_continuations.containsKey(token));
    _continuations[token] = _PreviewContinuation(
      providerCursor: providerCursor,
      executionId: preview.executionId,
      pageOrdinal: preview.pageOrdinal + 1,
      projectId: context.projectId!,
      principalId: context.principalId!,
      roleId: context.roleId,
      sourceId: preview.generation.sourceId!,
      session: preview.session,
      generation: preview.generation,
      databaseId: preview.databaseId,
      tableId: preview.tableId,
      projection: preview.projection,
      limit: preview.page.limit,
      plan: preview.canonicalPlan,
      authority: preview.authority,
      expiresAt: preview.expiresAt,
    );
    return EngineResult.success(token);
  }

  void invalidateContinuation(String cursor) {
    _continuations.remove(cursor);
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
      if (stored == null ||
          !_matchesContext(stored, context) ||
          !stored.expiresAt.isAfter(DateTime.now().toUtc())) {
        return _denied('preview.reference_unavailable');
      }
      final current = await _reauthorize(
        session: stored.session,
        generation: stored.generation,
        databaseId: stored.databaseId,
        tableId: stored.tableId,
        authority: stored.authority,
        context: context,
      );
      if (!identical(_entries[token], stored))
        return _denied('preview.reference_unavailable');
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

  /// Resolves a preview-issued reference into the provider binding consumed by
  /// B01. The returned intent remains preview and carries only preview grants.
  Future<EngineResult<RegisteredQueryPlanBinding>> resolveProviderBinding(
    AuthorizedPlan plan,
    OperationContext context,
  ) async {
    final token = _token(plan);
    if (token == null) return _denied('preview.reference_unavailable');
    final resolved = await resolveCurrentPreview(plan, context);
    if (resolved is! EngineSuccess<RegisteredCatalogPreview>) {
      return EngineResult<RegisteredQueryPlanBinding>.failure(
        (resolved as EngineFailed<RegisteredCatalogPreview>).failure,
      );
    }
    final preview = resolved.value;
    return EngineResult.success(
      RegisteredQueryPlanBinding(
        plan: preview.canonicalPlan,
        session: preview.session,
        generation: preview.generation,
        databaseId: preview.databaseId,
        tableIds: <TableId>[preview.tableId],
        page: preview.page,
        authority: preview.authority,
        planIdentity: token,
        intent: RegisteredQueryPlanIntent.preview,
      ),
    );
  }

  bool containsPlan(AuthorizedPlan plan) {
    final token = _token(plan);
    final entry = token == null ? null : _entries[token];
    return entry != null && entry.expiresAt.isAfter(DateTime.now().toUtc());
  }

  int invalidateSession(SessionRef session, SourceGenerationStamp generation) {
    final tokens = _entries.entries
        .where(
          (entry) =>
              entry.value.session.value == session.value &&
              entry.value.generation == generation,
        )
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final token in tokens) {
      _entries.remove(token);
    }
    _continuations.removeWhere(
      (_, continuation) =>
          continuation.session.value == session.value &&
          continuation.generation == generation,
    );
    return tokens.length;
  }

  Future<EngineResult<void>> reauthorizeResultIdentity({
    required QueryPlanIdentity identity,
    required ResultPageLease page,
    required OperationContext context,
  }) async {
    if (page.intent != ResultReadIntent.preview ||
        page.queryPlanIdentity == null ||
        page.queryPlanIdentity!.planId != identity.planId ||
        page.queryPlanIdentity!.revision != identity.revision ||
        page.queryPlanIdentity!.schemaFingerprint !=
            identity.schemaFingerprint ||
        page.parentResults.isNotEmpty) {
      return _denied('preview.result_identity_unavailable');
    }
    final authorized = AuthorizedPlan(
      schemaVersion: 2,
      fields: <String, Object?>{'authorizationRef': identity.planId},
    );
    final resolved = await resolveCurrentPreview(authorized, context);
    if (resolved is! EngineSuccess<RegisteredCatalogPreview>) {
      return EngineResult<void>.failure(
        (resolved as EngineFailed<RegisteredCatalogPreview>).failure,
      );
    }
    final preview = resolved.value;
    if (page.pageOrdinal != preview.pageOrdinal ||
        page.executionId != preview.executionId ||
        page.requestedCursor != preview.requestedCursor) {
      return _denied('preview.result_identity_unavailable');
    }
    final schema = preview.authority.schema;
    final provenance = page.schemas.length == 1 ? page.schemas.single : null;
    final batch = page.page.maskedBatchForErrorAwareProcessing;
    if (identity.revision != preview.canonicalPlan.revision ||
        identity.schemaFingerprint != schema.fingerprint ||
        page.requestId != context.requestId ||
        page.projectId != preview.generation.projectId ||
        page.principalId != context.principalId ||
        page.roleId != context.roleId ||
        page.modelRevision != preview.canonicalPlan.revision ||
        provenance == null ||
        provenance.session.value != preview.session.value ||
        provenance.generation != preview.generation ||
        provenance.databaseId != preview.databaseId ||
        provenance.schemaRevision != schema.revision ||
        provenance.schemaFingerprint != schema.fingerprint ||
        provenance.privacy.generation != preview.authority.privacy.generation ||
        provenance.privacy.label != preview.authority.privacy.label ||
        provenance.privacy.policyRevision !=
            preview.authority.privacy.policyRevision ||
        provenance.privacy.labelRevision !=
            preview.authority.privacy.labelRevision ||
        provenance.privacy.purposeId != preview.authority.privacy.purposeId ||
        provenance.privacy.audienceId != preview.authority.privacy.audienceId ||
        provenance.privacy.evidenceId != preview.authority.privacy.evidenceId ||
        provenance.grants.length != preview.authority.grants.length ||
        !List<bool>.generate(
          provenance.grants.length,
          (index) =>
              provenance.grants[index].value ==
              preview.authority.grants[index].ref.value,
        ).every((same) => same) ||
        !page.authorizedColumnIds.containsAll(preview.projection) ||
        page.authorizedColumnIds.length != preview.projection.length ||
        batch.rows.length > preview.page.limit ||
        (batch.continuation != null &&
            !_continuationMatchesPage(
              batch.continuation!,
              preview,
              page,
              context,
            )) ||
        batch.columns.length != preview.projection.length ||
        !List<bool>.generate(
          batch.columns.length,
          (index) => batch.columns[index].id == preview.projection[index],
        ).every((same) => same) ||
        page.expiresAt.isAfter(preview.expiresAt)) {
      return _denied('preview.result_identity_unavailable');
    }
    return const EngineResult.success(null);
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
        resource: SecurityResource(
          kind: ReadPermissionOperations.sourceResource,
          id: generation.sourceId!,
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
        operations: const <String>[ReadPermissionOperations.previewRead],
      ),
    ],
    expectedGrants: authority.grants,
    context: context,
  );

  bool _validCanonicalPreview(
    QueryPlan plan,
    SourceGenerationStamp generation,
    String databaseId,
    String tableId,
    List<String> projection,
    PageRequest page,
    SchemaSnapshot schema,
    OperationContext context,
  ) {
    if (projection.isEmpty ||
        projection.toSet().length != projection.length ||
        page.limit < 1 ||
        page.limit > 1000 ||
        page.cursor != null ||
        schema.schemaVersion != 2 ||
        schema.sourceId != generation.sourceId ||
        schema.databaseId != databaseId ||
        schema.revision < 1 ||
        schema.fingerprint.isEmpty ||
        schema.nextCursor != null ||
        schema.tables.length != 1 ||
        schema.tables.single.id != tableId ||
        projection.any(
          (id) =>
              !schema.tables.single.columns.any((column) => column.id == id),
        ) ||
        plan.sourceScopes.length != 1 ||
        plan.sourceScopes.single != generation.sourceId ||
        plan.revision != context.modelRevision ||
        plan.limit != page.limit ||
        plan.securityScope.principalId != context.principalId ||
        plan.securityScope.roleId != context.roleId ||
        !_sameStrings(plan.projection, projection) ||
        plan.parameterValues.isNotEmpty ||
        plan.filters.isNotEmpty ||
        plan.aggregates.isNotEmpty ||
        plan.order.isNotEmpty) {
      return false;
    }
    final ast = plan.ast.fields;
    if (plan.ast.schemaVersion != 2 ||
        ast.length != 3 ||
        ast['op'] != 'project' ||
        ast['columns'] is! List ||
        !_sameStrings(
          (ast['columns'] as List).whereType<String>().toList(),
          projection,
        )) {
      return false;
    }
    final input = ast['input'];
    return input is Map<String, Object?> &&
        input.length == 2 &&
        input['op'] == 'scan' &&
        input['tableId'] == tableId;
  }

  bool _hasExactPreviewGrants(
    CurrentQueryAuthority authority,
    SourceGenerationStamp generation,
    String databaseId,
    String tableId,
  ) {
    final grants = authority.grants;
    bool has(String kind, String id, String op) => grants.any(
      (grant) =>
          grant.scope.resource.kind == kind &&
          grant.scope.resource.id == id &&
          grant.scope.operations.length == 1 &&
          grant.scope.operations.single == op,
    );
    return grants.length == 3 &&
        has(
          ReadPermissionOperations.sourceResource,
          generation.sourceId!,
          ReadPermissionOperations.catalogRead,
        ) &&
        has(
          ReadPermissionOperations.databaseResource,
          databaseId,
          ReadPermissionOperations.catalogRead,
        ) &&
        has(
          ReadPermissionOperations.tableResource,
          tableId,
          ReadPermissionOperations.previewRead,
        );
  }

  bool _sameAuthority(
    CurrentQueryAuthority left,
    CurrentQueryAuthority right,
  ) =>
      left.session.value == right.session.value &&
      left.generation == right.generation &&
      left.schema.sourceId == right.schema.sourceId &&
      left.schema.databaseId == right.schema.databaseId &&
      left.schema.revision == right.schema.revision &&
      left.schema.fingerprint == right.schema.fingerprint &&
      left.privacy.generation == right.privacy.generation &&
      left.privacy.label == right.privacy.label &&
      left.privacy.policyRevision == right.privacy.policyRevision &&
      left.privacy.labelRevision == right.privacy.labelRevision &&
      left.privacy.purposeId == right.privacy.purposeId &&
      left.privacy.audienceId == right.privacy.audienceId &&
      left.privacy.evidenceId == right.privacy.evidenceId &&
      left.grants.length == right.grants.length &&
      List<bool>.generate(
        left.grants.length,
        (i) =>
            left.grants[i].ref.value == right.grants[i].ref.value &&
            left.grants[i].grantRevision == right.grants[i].grantRevision &&
            left.grants[i].policyRevision == right.grants[i].policyRevision &&
            left.grants[i].expiresAt == right.grants[i].expiresAt,
      ).every((same) => same);

  bool _matchesContinuation(
    _PreviewContinuation continuation, {
    required QueryPlan canonicalPlan,
    required SessionRef session,
    required SourceGenerationStamp generation,
    required String databaseId,
    required String tableId,
    required List<String> projection,
    required int limit,
    required String publicCursor,
    required CurrentQueryAuthority authority,
    required OperationContext context,
  }) =>
      _validCursor(publicCursor) &&
      continuation.projectId == context.projectId &&
      continuation.principalId == context.principalId &&
      continuation.roleId == context.roleId &&
      continuation.sourceId == generation.sourceId &&
      continuation.session.value == session.value &&
      continuation.generation == generation &&
      continuation.databaseId == databaseId &&
      continuation.tableId == tableId &&
      continuation.limit == limit &&
      continuation.expiresAt.isAfter(DateTime.now().toUtc()) &&
      _sameStrings(continuation.projection, projection) &&
      _samePlan(continuation.plan, canonicalPlan) &&
      _sameAuthority(continuation.authority, authority) &&
      _matchesContext(
        RegisteredCatalogPreview(
          canonicalPlan: continuation.plan,
          session: continuation.session,
          generation: continuation.generation,
          databaseId: continuation.databaseId,
          tableId: continuation.tableId,
          projection: continuation.projection,
          page: PageRequest(limit: continuation.limit),
          authority: continuation.authority,
          expiresAt: continuation.expiresAt,
          executionId: continuation.executionId,
          pageOrdinal: continuation.pageOrdinal,
          requestedCursor: null,
        ),
        context,
      );

  bool _samePlan(QueryPlan left, QueryPlan right) =>
      const QueryPlanSnapshot().same(left, right);

  bool _continuationMatchesPage(
    String cursor,
    RegisteredCatalogPreview preview,
    ResultPageLease page,
    OperationContext context,
  ) {
    final continuation = _continuations[cursor];
    if (continuation == null) return false;
    return continuation.executionId == preview.executionId &&
        continuation.pageOrdinal == preview.pageOrdinal + 1 &&
        continuation.projectId == page.projectId &&
        continuation.principalId == page.principalId &&
        continuation.roleId == page.roleId &&
        continuation.sourceId == preview.generation.sourceId &&
        continuation.session.value == preview.session.value &&
        continuation.generation == preview.generation &&
        continuation.databaseId == preview.databaseId &&
        continuation.tableId == preview.tableId &&
        continuation.limit == preview.page.limit &&
        _sameStrings(continuation.projection, preview.projection) &&
        _samePlan(continuation.plan, preview.canonicalPlan) &&
        _sameAuthority(continuation.authority, preview.authority) &&
        continuation.expiresAt.isAfter(DateTime.now().toUtc()) &&
        continuation.expiresAt.isAfter(context.deadlineUtc) == false;
  }

  bool _validCursor(String cursor) =>
      cursor.length == 43 && RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(cursor);

  bool _validProviderCursor(String cursor) =>
      cursor.isNotEmpty && cursor.length <= 2048 && !cursor.contains('\u0000');

  bool _matchesContext(
    RegisteredCatalogPreview preview,
    OperationContext context,
  ) =>
      context.projectId == preview.generation.projectId &&
      context.principalId == preview.canonicalPlan.securityScope.principalId &&
      context.roleId == preview.canonicalPlan.securityScope.roleId &&
      context.modelRevision == preview.canonicalPlan.revision &&
      context.sourceScope.length == 1 &&
      context.sourceScope.single == preview.generation.sourceId;

  bool _sameStrings(List<String> left, List<String> right) =>
      left.length == right.length &&
      List<bool>.generate(
        left.length,
        (i) => left[i] == right[i],
      ).every((v) => v);

  QueryPlan _snapshotPlan(QueryPlan plan) => QueryPlan(
    sourceScopes: plan.sourceScopes,
    ast: RelationalQueryAst(
      schemaVersion: plan.ast.schemaVersion,
      fields: _snapshotMap(plan.ast.fields),
    ),
    parameterValues: plan.parameterValues,
    projection: plan.projection,
    filters: [
      for (final f in plan.filters)
        QueryPredicate(
          schemaVersion: f.schemaVersion,
          fields: _snapshotMap(f.fields),
        ),
    ],
    aggregates: [
      for (final a in plan.aggregates)
        QueryAggregate(
          schemaVersion: a.schemaVersion,
          fields: _snapshotMap(a.fields),
        ),
    ],
    order: plan.order,
    limit: plan.limit,
    securityScope: SecurityScope(
      principalId: plan.securityScope.principalId,
      roleId: plan.securityScope.roleId,
    ),
    revision: plan.revision,
  );

  Map<String, Object?> _snapshotMap(Map<String, Object?> value) =>
      Map<String, Object?>.unmodifiable({
        for (final entry in value.entries) entry.key: _snapshot(entry.value),
      });

  Object? _snapshot(Object? value) {
    if (value is Map<String, Object?>) return _snapshotMap(value);
    if (value is Map)
      return Map<Object?, Object?>.unmodifiable({
        for (final entry in value.entries)
          _snapshot(entry.key): _snapshot(entry.value),
      });
    if (value is List) return List<Object?>.unmodifiable(value.map(_snapshot));
    return value;
  }

  DateTime _expiry(
    OperationContext context,
    List<PermissionGrantSnapshot> grants,
  ) {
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

  String _newToken() =>
      base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(
      code: code,
      message: 'Current catalog preview authority is unavailable.',
    ),
  );
}
