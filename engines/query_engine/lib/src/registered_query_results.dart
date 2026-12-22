import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'authorized_derived_result_evaluator.dart';
import 'registered_catalog_preview.dart';
import 'registered_catalog_preview_execution.dart';
import 'registered_import_dataset_execution.dart';
import 'registered_query_derivation.dart';
import 'registered_query_execution.dart';
import 'registered_query_lineage.dart';
import 'result_ownership_registry.dart';
import 'result_page_authority_metadata.dart';

typedef ReauthorizeResultPage = Future<EngineResult<void>> Function(
  ResultPageLease page,
  OperationContext context,
);

/// Process-local R2 registry with current authority and exact lineage.
final class RegisteredQueryResults
    with ResultOwnershipOperations
    implements ErrorAwareQueryResultsPort, ResultAuthorityMetadataResolverPort {
  RegisteredQueryResults({
    this.reauthorize,
    this.execution,
    this.catalogPreviews,
    this.previewExecution,
    this.derivedEvaluator,
    this.importedDatasetAuthority,
    this.maxEntries = 128,
    this.maxBytes = 128 * 1024 * 1024,
  }) {
    if (maxEntries < 1 || maxBytes < 1) {
      throw ArgumentError('Result registry bounds must be positive.');
    }
  }

  final ReauthorizeResultPage? reauthorize;
  final RegisteredQueryExecution? execution;
  final RegisteredCatalogPreviews? catalogPreviews;
  final RegisteredCatalogPreviewExecution? previewExecution;
  final AuthorizedDerivedResultEvaluator? derivedEvaluator;
  final ImportedDatasetAuthorityPort? importedDatasetAuthority;
  final int maxEntries;
  final int maxBytes;
  final RegisteredQueryLineage _lineage = const RegisteredQueryLineage();
  final Map<String, _StoredPage> _pages = {};
  final ResultOwnershipRegistry _ownerships = ResultOwnershipRegistry();
  @override
  ResultOwnershipRegistry get ownershipRegistry => _ownerships;
  final ResultRevocationOwners _revocationOwners = ResultRevocationOwners();
  final StreamController<QueryResultRevocation> _revocations =
      StreamController<QueryResultRevocation>.broadcast(sync: true);
  int _retainedBytes = 0;
  int get retainedBytes => _retainedBytes;

  /// Returns only identity, scope, grant, privacy and expiry metadata. This
  /// method does not return or copy the stored result page payload.
  @override
  Future<EngineResult<ResultPageAuthorityMetadata>>
  resolveCurrentResultAuthorityMetadata(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    context.checkActive();
    final stored = _pages[ref.value];
    final page = stored?.page;
    final sources = page?.schemas
        .map((schema) => schema.generation.sourceId)
        .toSet();
    if (page == null ||
        page.ref.value != ref.value ||
        context.projectId != page.projectId ||
        context.principalId != page.principalId ||
        context.roleId != page.roleId ||
        context.modelRevision != page.modelRevision ||
        sources == null ||
        sources.isEmpty ||
        sources.contains(null) ||
        context.sourceScope.toSet().length != context.sourceScope.length ||
        !context.sourceScope.toSet().containsAll(sources) ||
        !page.expiresAt.isAfter(DateTime.now().toUtc())) {
      return _denied('result.input_authority_unavailable');
    }
    return EngineResult.success(ResultPageAuthorityMetadata.fromLease(page));
  }

  /// Revokes session-owned pages and their descendants after a permission or
  /// profile-generation transition. The invalidation scope must be current.
  int invalidateSession({
    required SessionRef session,
    required SourceGenerationStamp generation,
    required OperationContext context,
  }) {
    if (context.projectId != generation.projectId ||
        generation.sourceId == null ||
        !context.sourceScope.contains(generation.sourceId)) {
      throw StateError('Result invalidation scope is unavailable.');
    }
    final refs = _pages.entries
        .where(
          (entry) => entry.value.page.schemas.any(
            (schema) =>
                schema.session.value == session.value &&
                schema.generation == generation,
          ),
        )
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final ref in refs) {
      _revokeTree(ref, QueryResultRevocationReason.grantChanged);
    }
    return refs.length;
  }

  /// Registers a reauthorized root provider page.
  Future<EngineResult<QueryResultRef>> registerCurrentPage(
    ResultPageLease page,
    OperationContext context,
  ) => _registerPage(
    page,
    context,
    allowDerived: false,
    requiresBoundPlan: false,
  );

  /// Registers a leaf emitted by RegisteredImportedDatasetExecution. Its
  /// current dataset authority is re-resolved during registration and every
  /// subsequent result lookup; generic callers cannot register import leaves.
  Future<EngineResult<QueryResultRef>> registerCurrentImportedPage(
    ResultPageLease page,
    ImportedDatasetAuthoritySnapshot authority,
    OperationContext context,
  ) => _registerPage(
    page,
    context,
    allowDerived: false,
    requiresBoundPlan: false,
    allowImported: true,
    importAuthority: authority,
  );

  Future<EngineResult<QueryResultRef>> registerCurrentPreviewPage(
    ResultPageLease page,
    OperationContext context,
  ) => _registerPage(
    page,
    context,
    allowDerived: false,
    requiresBoundPlan: false,
    allowPreview: true,
  );

  Future<EngineResult<QueryResultRef>> _registerExecutionPage(
    ResultPageLease page,
    OperationContext context,
  ) => _registerPage(
    page,
    context,
    allowDerived: false,
    requiresBoundPlan: true,
  );

  Future<void> _revokeExecutionPage(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final stored = _pages[ref.value];
    if (stored != null && _lineage.matchesContext(stored.page, context)) {
      _revokeTree(ref.value, QueryResultRevocationReason.released);
    }
  }

  Future<EngineResult<QueryResultRef>> _registerDerivedPage(
    ResultPageLease page,
    OperationContext context,
  ) => _registerPage(
    page,
    context,
    allowDerived: true,
    requiresBoundPlan: false,
  );

  Future<bool> _reauthorizePreviewPage(
    ResultPageLease page,
    OperationContext context,
  ) async {
    final identity = page.queryPlanIdentity;
    final previews = catalogPreviews;
    if (identity == null || previews == null) return false;
    return await previews.reauthorizeResultIdentity(
      identity: identity,
      page: page,
      context: context,
    ) is EngineSuccess<void>;
  }

  Future<EngineResult<void>> _reauthorizeImported(
    ImportedDatasetAuthoritySnapshot expected,
    OperationContext context, {
    ResultPageLease? page,
  }) async {
    final port = importedDatasetAuthority;
    if (port == null) return _denied('result.import_authority_unavailable');
    final scoped = page == null
        ? context
        : _lineage.scopeForInput(page, context);
    if (scoped == null) return _denied('result.import_authority_unavailable');
    final current = await port.reauthorize(expected: expected, context: scoped);
    if (current is! EngineSuccess<ImportedDatasetAuthoritySnapshot> ||
        !expected.sameAuthorityAs(current.value)) {
      return _denied('result.import_authority_changed');
    }
    return const EngineResult.success(null);
  }

  bool _matchesImportedPage(
    ResultPageLease page,
    ImportedDatasetAuthoritySnapshot authority,
  ) {
    final expectedColumns = authority.schema.tables.single.columns;
    final batch = page.page.maskedBatchForErrorAwareProcessing;
    if (page.intent != ResultReadIntent.importData ||
        page.schemas.length != 1 ||
        page.authorizedColumnIds.length != expectedColumns.length ||
        batch.partial ||
        batch.continuation != null ||
        batch.rows.length != authority.rowCount ||
        batch.columns.length != expectedColumns.length ||
        !List<bool>.generate(
          expectedColumns.length,
          (index) =>
              batch.columns[index].id == expectedColumns[index].id &&
              batch.columns[index].name ==
                  expectedColumns[index].physicalName &&
              batch.columns[index].logicalType ==
                  expectedColumns[index].logicalType &&
              batch.columns[index].nullable == expectedColumns[index].nullable,
        ).every((matches) => matches)) {
      return false;
    }
    final schema = page.schemas.single;
    final grant = authority.grants.single;
    return page.projectId == authority.generation.projectId &&
        page.principalId == authority.principalId &&
        page.roleId == authority.roleId &&
        page.modelRevision == authority.modelRevision &&
        schema.session.value == authority.session.value &&
        schema.generation == authority.generation &&
        schema.databaseId == authority.datasetId &&
        schema.schemaRevision == authority.datasetRevision &&
        schema.schemaFingerprint == authority.schema.fingerprint &&
        _samePrivacyStamp(schema.privacy, authority.privacy) &&
        schema.grants.length == authority.grants.length &&
        schema.grants.single.value == grant.ref.value &&
        page.authorizedColumnIds.containsAll(
          authority.schema.tables.single.columns.map((column) => column.id),
        );
  }

  bool _samePrivacyStamp(SourcePrivacyStamp left, SourcePrivacyStamp right) =>
      left.generation == right.generation &&
      left.label == right.label &&
      left.policyRevision == right.policyRevision &&
      left.labelRevision == right.labelRevision &&
      left.purposeId == right.purposeId &&
      left.audienceId == right.audienceId &&
      left.evidenceId == right.evidenceId;

  Future<EngineResult<QueryResultRef>> _registerPage(
    ResultPageLease page,
    OperationContext context, {
    required bool allowDerived,
    required bool requiresBoundPlan,
    bool allowPreview = false,
    bool allowImported = false,
    ImportedDatasetAuthoritySnapshot? importAuthority,
  }) async {
    try {
      context.checkActive();
      final initialScope = List<String>.unmodifiable(context.sourceScope);
      final now = DateTime.now().toUtc();
      List<ResultPageLease>? parents;
      if ((!allowDerived &&
              (page.parentResults.isNotEmpty ||
                  page.transformPlanIdentity != null)) ||
          (allowDerived && page.parentResults.isEmpty) ||
          (requiresBoundPlan && page.queryPlanIdentity == null) ||
          (page.intent == ResultReadIntent.preview && !allowPreview) ||
          (page.intent == ResultReadIntent.importData &&
              (!allowImported ||
                  importAuthority == null ||
                  page.queryPlanIdentity != null ||
                  page.transformPlanIdentity != null ||
                  page.parentResults.isNotEmpty)) ||
          (page.intent != ResultReadIntent.importData &&
              (allowImported || importAuthority != null)) ||
          (allowPreview &&
              (page.intent != ResultReadIntent.preview ||
                  page.queryPlanIdentity == null ||
                  page.pageOrdinal < 0 ||
                  page.pageOrdinal > 255 ||
                  (page.pageOrdinal == 0 && page.requestedCursor != null) ||
                  (page.pageOrdinal > 0 &&
                      (page.executionId == null ||
                          page.requestedCursor == null)) ||
                  page.parentResults.isNotEmpty))) {
        return _denied('result.registration_denied');
      }
      if (_pages.containsKey(page.ref.value) ||
          !_lineage.matchesContext(page, context) ||
          (page.intent != ResultReadIntent.importData &&
              page.queryPlanIdentity == null &&
              page.transformPlanIdentity == null) ||
          (page.parentResults.isNotEmpty &&
              page.transformPlanIdentity == null) ||
          !page.expiresAt.isAfter(now) ||
          page.expiresAt.isAfter(now.add(const Duration(minutes: 5))) ||
          page.expiresAt.isAfter(context.deadlineUtc)) {
        return _denied('result.registration_denied');
      }
      if (allowImported && !_matchesImportedPage(page, importAuthority!)) {
        return _denied('result.import_authority_unavailable');
      }
      if (page.parentResults.isNotEmpty) {
        parents = await _lineage.resolveParents(
          child: page,
          context: context,
          resolveCurrent: _resolveInputWithinScope,
        );
        if (parents == null)
          return _denied('result.derived_parent_unavailable');
      }
      final authority = reauthorize;
      if (allowImported &&
          await _reauthorizeImported(importAuthority!, context, page: page)
              is! EngineSuccess<void>) {
        return _denied('result.import_authority_unavailable');
      }
      if (allowPreview && !await _reauthorizePreviewPage(page, context)) {
        return _denied('result.preview_authority_unavailable');
      }
      if (!allowPreview &&
          !allowImported &&
          !requiresBoundPlan &&
          (authority == null ||
              await authority(page, context) is! EngineSuccess<void>)) {
        return _denied('result.current_authority_unavailable');
      }
      final planIdentity = page.queryPlanIdentity;
      final executor = execution;
      if (requiresBoundPlan && (planIdentity == null || executor == null)) {
        return _denied('result.query_plan_unavailable');
      }
      if (planIdentity != null &&
          executor != null &&
          !allowPreview &&
          await executor.reauthorizeResultIdentity(
            page: page,
            context: context,
            requireBoundPlan: requiresBoundPlan,
          ) is! EngineSuccess<void>) {
        return _denied('result.query_plan_unavailable');
      }
      context.checkActive();
      if (!_sameStringList(initialScope, context.sourceScope) ||
          _pages.containsKey(page.ref.value) ||
          !_lineage.matchesContext(page, context)) {
        return _denied('result.registration_denied');
      }
      if (parents != null) {
        final after = await _lineage.resolveParents(
          child: page,
          context: context,
          resolveCurrent: _resolveInputWithinScope,
        );
        if (after == null || !_lineage.sameParents(parents, after)) {
          return _denied('result.derived_parent_changed');
        }
      }
      if (allowPreview && !await _reauthorizePreviewPage(page, context)) {
        return _denied('result.preview_authority_changed');
      }
      if (allowImported &&
          await _reauthorizeImported(importAuthority!, context, page: page)
              is! EngineSuccess<void>) {
        return _denied('result.import_authority_changed');
      }
      context.checkActive();
      if (_pages.containsKey(page.ref.value) ||
          !_sameStringList(initialScope, context.sourceScope) ||
          !_lineage.matchesContext(page, context)) {
        return _denied('result.registration_denied');
      }
      _evictExpired(DateTime.now().toUtc());
      if (!page.expiresAt.isAfter(DateTime.now().toUtc()) ||
          (parents != null &&
              parents.any((parent) {
                final current = _pages[parent.ref.value];
                return current == null ||
                    !identical(current.page, parent) ||
                    !current.page.expiresAt.isAfter(DateTime.now().toUtc());
              }))) {
        return _denied('result.registration_denied');
      }
      final bytes = page.page.measuredBytes;
      if (_pages.length >= maxEntries || bytes > maxBytes - _retainedBytes) {
        return _denied('result.registry_capacity_exceeded');
      }
      final stored = _StoredPage(
        page: page,
        requiresBoundPlan: requiresBoundPlan,
        importAuthority: importAuthority,
      );
      _pages[page.ref.value] = stored;
      for (final parent in page.parentResults) {
        _pages[parent.value]?.children.add(page.ref.value);
      }
      _retainedBytes += bytes;
      return EngineResult.success(page.ref);
    } on Object {
      return _denied('result.registration_denied');
    }
  }

  DateTime _derivedExpiry(
    List<QueryResultRef> parents,
    OperationContext context,
  ) {
    var expiry = DateTime.now().toUtc().add(const Duration(seconds: 30));
    if (context.deadlineUtc.isBefore(expiry)) expiry = context.deadlineUtc;
    for (final parent in parents) {
      final stored = _pages[parent.value];
      if (stored == null)
        return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      if (stored.page.expiresAt.isBefore(expiry))
        expiry = stored.page.expiresAt;
    }
    return expiry;
  }

  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) async* {
    final previews = catalogPreviews;
    if (previews != null && previews.containsPlan(plan)) {
      final preview = previewExecution;
      if (preview == null) {
        context.checkActive();
        yield const EngineResult.failure(
          EngineFailure(
            code: 'preview.execution_unavailable',
            message: 'Authorized catalog preview execution is unavailable.',
          ),
        );
        return;
      }
      yield* preview.execute(
        plan,
        context,
        registerCurrentPreviewPage,
        revokePreviewPage: _revokeExecutionPage,
      );
      return;
    }
    final executor = execution;
    if (executor == null) {
      context.checkActive();
      yield const EngineResult.failure(
        EngineFailure(
          code: 'query.plan_registry_unavailable',
          message: 'Authorized query plan resolution is unavailable.',
        ),
      );
      return;
    }
    yield* executor.execute(
      plan,
      context,
      _registerExecutionPage,
      revokePage: _revokeExecutionPage,
    );
  }

  /// Executes a registered DirectQuery plan against current provider state.
  /// The registered execution cache is invalidated and bypassed before reads;
  /// output pages still use the same private bound-plan registration route.
  Stream<EngineResult<QueryResultRef>> executeFreshWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) async* {
    final previews = catalogPreviews;
    if (previews != null && previews.containsPlan(plan)) {
      context.checkActive();
      yield const EngineResult.failure(
        EngineFailure(
          code: 'query.refresh_preview_unsupported',
          message: 'Current source refresh is unavailable for this plan.',
        ),
      );
      return;
    }
    final executor = execution;
    if (executor == null) {
      context.checkActive();
      yield const EngineResult.failure(
        EngineFailure(
          code: 'query.plan_registry_unavailable',
          message: 'Authorized query plan resolution is unavailable.',
        ),
      );
      return;
    }
    yield* executor.execute(
      plan,
      context,
      _registerExecutionPage,
      revokePage: _revokeExecutionPage,
      forceRefresh: true,
    );
  }

  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final page = await resolveCurrentResultPage(ref, context);
    if (page is! EngineSuccess<ResultPageLease>) {
      return EngineResult.failure(
        (page as EngineFailed<ResultPageLease>).failure,
      );
    }
    // R1 cannot represent R2 lineage without loss.
    return _denied('result.r1_lineage_unrepresentable');
  }

  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    context.checkActive();
    final stored = _pages[ref.value];
    if (stored == null || !_lineage.matchesContext(stored.page, context)) {
      // A reference is not authority. In particular, a caller with a forged
      // or mismatched context must not be able to revoke the owner's entry.
      return _denied('result.reference_unavailable');
    }
    if (!stored.page.expiresAt.isAfter(DateTime.now().toUtc())) {
      _revokeIfCurrent(ref.value, stored, QueryResultRevocationReason.expired);
      return _denied('result.reference_unavailable');
    }
    final authority = reauthorize;
    final isPreview = stored.page.intent == ResultReadIntent.preview;
    final isImport = stored.page.intent == ResultReadIntent.importData;
    final authorized = isPreview
        ? await _reauthorizePreviewPage(stored.page, context)
        : isImport
        ? stored.importAuthority != null &&
              _matchesImportedPage(stored.page, stored.importAuthority!) &&
              await _reauthorizeImported(
                stored.importAuthority!,
                context,
                page: stored.page,
              ) is EngineSuccess<void>
        : stored.requiresBoundPlan ||
              authority != null &&
                  await authority(stored.page, context) is EngineSuccess<void>;
    // The async authority callback may race with release and reuse of the
    // same opaque ref. Never apply its answer to a different registry entry.
    if (!_isCurrent(ref.value, stored)) {
      return _denied('result.reference_unavailable');
    }
    if (!authorized) {
      _revokeIfCurrent(
        ref.value,
        stored,
        QueryResultRevocationReason.grantChanged,
      );
      return _denied('result.current_authority_unavailable');
    }
    final queryIdentity = stored.page.queryPlanIdentity;
    final executor = execution;
    if (!isPreview && queryIdentity != null && executor != null) {
      final currentPlan = await executor.reauthorizeResultIdentity(
        page: stored.page,
        context: context,
        requireBoundPlan: stored.requiresBoundPlan,
      );
      if (!_isCurrent(ref.value, stored) ||
          currentPlan is! EngineSuccess<void>) {
        _revokeIfCurrent(
          ref.value,
          stored,
          QueryResultRevocationReason.profileChanged,
        );
        return _denied('result.query_plan_unavailable');
      }
    }
    if (!isPreview &&
        stored.requiresBoundPlan &&
        (queryIdentity == null || executor == null)) {
      _revokeIfCurrent(
        ref.value,
        stored,
        QueryResultRevocationReason.profileChanged,
      );
      return _denied('result.query_plan_unavailable');
    }
    final transformIdentity = stored.page.transformPlanIdentity;
    if (transformIdentity != null) {
      final evaluator = derivedEvaluator;
      if (evaluator == null) {
        _revokeIfCurrent(
          ref.value,
          stored,
          QueryResultRevocationReason.profileChanged,
        );
        return _denied('result.transform_plan_unavailable');
      }
      final currentPlan = await evaluator.pipelineResolver.resolve(
        transformIdentity.pipelineId,
        expectedRevision: transformIdentity.revision,
        context: context,
      );
      if (!_isCurrent(ref.value, stored) ||
          currentPlan is! EngineSuccess<StoredTransformPipeline> ||
          currentPlan.value.identity.schemaVersion !=
              transformIdentity.schemaVersion ||
          currentPlan.value.identity.revision != transformIdentity.revision) {
        _revokeIfCurrent(
          ref.value,
          stored,
          QueryResultRevocationReason.profileChanged,
        );
        return _denied('result.transform_plan_unavailable');
      }
    }
    for (final parent in stored.page.parentResults) {
      final result = await _resolveInputWithinScope(parent, context);
      if (result is! EngineSuccess<ResultPageLease>) {
        _revokeIfCurrent(
          ref.value,
          stored,
          QueryResultRevocationReason.profileChanged,
        );
        return _denied('result.parent_authority_unavailable');
      }
    }
    context.checkActive();
    if (!_isCurrent(ref.value, stored) ||
        !stored.page.expiresAt.isAfter(DateTime.now().toUtc())) {
      _revokeIfCurrent(ref.value, stored, QueryResultRevocationReason.expired);
      return _denied('result.reference_unavailable');
    }
    return EngineResult.success(stored.page);
  }

  Future<EngineResult<ResultPageLease>> _resolveInputWithinScope(
    QueryResultRef reference,
    OperationContext context,
  ) async {
    final input = _pages[reference.value]?.page;
    final scoped = input == null
        ? null
        : _lineage.scopeForInput(input, context);
    if (scoped == null) return _denied('result.input_authority_unavailable');
    return resolveCurrentResultPage(reference, scoped);
  }

  /// Used by a trusted consumer traversing parent refs from a resolved lease.
  /// Derives the parent's scope from the registry and rechecks its authority.
  Future<EngineResult<ResultPageLease>> resolveAuthorizedAncestor(
    QueryResultRef reference,
    OperationContext context,
  ) => _resolveInputWithinScope(reference, context);

  @override
  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final result = await resolveCurrentResultPage(ref, context);
    return result is EngineSuccess<ResultPageLease>
        ? const EngineResult.success(null)
        : EngineResult.failure(
            (result as EngineFailed<ResultPageLease>).failure,
          );
  }

  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) =>
      _revocations.stream.where((event) {
        return _revocationOwners.matches(event, context);
      });

  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final stored = _pages[ref.value];
    if (stored == null) return const EngineResult.success(null);
    if (!_lineage.matchesContext(stored.page, context)) {
      return _denied('result.reference_unavailable');
    }
    _revokeTree(ref.value, QueryResultRevocationReason.released);
    return const EngineResult.success(null);
  }

  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(
    TransformPlanIdentity planIdentity,
    TransformPlan plan,
    Map<String, List<QueryResultRef>> declaredInputs,
    OperationContext context,
  ) async* {
    context.checkActive();
    final validatedInputs = RegisteredQueryDerivation.snapshotInputs(
      identity: planIdentity,
      plan: plan,
      declaredInputs: declaredInputs,
    );
    if (validatedInputs is! EngineSuccess<Map<String, List<QueryResultRef>>>) {
      yield EngineResult.failure(
        (validatedInputs as EngineFailed<Map<String, List<QueryResultRef>>>)
            .failure,
      );
      return;
    }
    final evaluator = derivedEvaluator;
    if (evaluator == null) {
      yield const EngineResult.failure(
        EngineFailure(
          code: 'result.transform_plan_unregistered',
          message: 'Authorized result derivation is unavailable.',
        ),
      );
      return;
    }
    final issuer = RegisteredQueryDerivation(
      evaluator: evaluator,
      registerPage: _registerDerivedPage,
      resolveExpiry: _derivedExpiry,
      resolveInput: _resolveInputWithinScope,
    );
    final result = await issuer.derive(
      identity: planIdentity,
      plan: plan,
      declaredInputs: validatedInputs.value,
      results: this,
      context: context,
    );
    yield result;
  }

  void _evictExpired(DateTime nowUtc) {
    final expired = _pages.values
        .where((stored) => !stored.page.expiresAt.isAfter(nowUtc))
        .map((stored) => stored.page.ref.value)
        .toList();
    for (final reference in expired) {
      _revokeTree(reference, QueryResultRevocationReason.expired);
    }
  }

  void _revokeTree(String value, QueryResultRevocationReason reason) {
    final stored = _pages.remove(value);
    if (stored == null) return;
    _ownerships.removeForResult(value);
    _retainedBytes -= stored.page.page.measuredBytes;
    _revocationOwners.record(value, stored.page);
    _revocations.add(
      QueryResultRevocation(ref: stored.page.ref, reason: reason),
    );
    for (final parent in stored.page.parentResults) {
      _pages[parent.value]?.children.remove(value);
    }
    for (final child in stored.children.toList()) {
      _revokeTree(child, reason);
    }
  }

  bool _isCurrent(String value, _StoredPage expected) =>
      identical(_pages[value], expected);

  void _revokeIfCurrent(
    String value,
    _StoredPage expected,
    QueryResultRevocationReason reason,
  ) {
    if (_isCurrent(value, expected)) _revokeTree(value, reason);
  }

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(
      code: code,
      message: 'Current query result authority is unavailable.',
    ),
  );
}

final class _StoredPage {
  _StoredPage({
    required this.page,
    this.requiresBoundPlan = false,
    this.importAuthority,
  });
  final ResultPageLease page;
  final bool requiresBoundPlan;
  final ImportedDatasetAuthoritySnapshot? importAuthority;
  final Set<String> children = <String>{};
}

bool _sameStringList(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}
