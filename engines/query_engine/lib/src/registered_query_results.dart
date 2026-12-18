import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Authority checks are supplied by the serial composition root. It must
/// reread the current source generation, each schema/grant/privacy tuple,
/// model revision, principal/role, purpose and audience; DTO construction is
/// never sufficient evidence.
typedef ReauthorizeResultPage = Future<EngineResult<void>> Function(
  ResultPageLease page,
  OperationContext context,
);

/// Process-local registry for the R2 result-reference family. References are
/// useful only while present here and while the injected current-authority
/// resolver succeeds. The registry revokes stored refs on release or lost
/// authority and never returns masked error cells through the legacy
/// clean-result API. Derived registration stays blocked until the shared
/// transform plan identity is representable.
final class RegisteredQueryResults implements ErrorAwareQueryResultsPort {
  RegisteredQueryResults({
    this.reauthorize,
    this.maxEntries = 128,
    this.maxBytes = 128 * 1024 * 1024,
  }) {
    if (maxEntries < 1 || maxBytes < 1) {
      throw ArgumentError('Result registry bounds must be positive.');
    }
  }

  final ReauthorizeResultPage? reauthorize;
  final int maxEntries;
  final int maxBytes;
  final Map<String, _StoredPage> _pages = {};
  final Map<String, (String, String, String?)> _revocationOwners = {};
  final StreamController<QueryResultRevocation> _revocations =
      StreamController<QueryResultRevocation>.broadcast(sync: true);
  int _retainedBytes = 0;
  int get retainedBytes => _retainedBytes;

  /// Registers only a current root provider/result page after a fresh
  /// authorization decision. Derived page registration is blocked until the
  /// shared transform contract carries the exact immutable plan identity.
  Future<EngineResult<QueryResultRef>> registerCurrentPage(
    ResultPageLease page,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final now = DateTime.now().toUtc();
      if (_pages.containsKey(page.ref.value) ||
          !_matchesContext(page, context) ||
          !page.expiresAt.isAfter(now) ||
          page.expiresAt.isAfter(now.add(const Duration(minutes: 5))) ||
          page.expiresAt.isAfter(context.deadlineUtc) ||
          page.parentResults.isNotEmpty) {
        return _denied('result.registration_denied');
      }
      final authority = reauthorize;
      if (authority == null ||
          await authority(page, context) is! EngineSuccess<void>) {
        return _denied('result.current_authority_unavailable');
      }
      context.checkActive();
      _evictExpired(DateTime.now().toUtc());
      final bytes = page.page.measuredBytes;
      if (_pages.length >= maxEntries || bytes > maxBytes - _retainedBytes) {
        return _denied('result.registry_capacity_exceeded');
      }
      _pages[page.ref.value] = _StoredPage(page: page);
      _retainedBytes += bytes;
      return EngineResult.success(page.ref);
    } on Object {
      return _denied('result.registration_denied');
    }
  }

  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) async* {
    // Plan issuance and provider transport still require the serial B01
    // resolver; this registry does not treat an opaque-shaped caller DTO as a
    // registered plan.
    context.checkActive();
    yield const EngineResult.failure(EngineFailure(
      code: 'query.plan_registry_unavailable',
      message: 'Authorized query plan resolution is unavailable.',
    ));
  }

  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final page = await resolveCurrentResultPage(ref, context);
    if (page is! EngineSuccess<ResultPageLease>) {
      return EngineResult.failure((page as EngineFailed<ResultPageLease>).failure);
    }
    // R1 provenance cannot represent R2 database, purpose/audience and
    // error-page lineage without loss. Never downgrade an R2 lease.
    return _denied('result.r1_lineage_unrepresentable');
  }

  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    context.checkActive();
    final stored = _pages[ref.value];
    if (stored == null || !_matchesContext(stored.page, context) ||
        !stored.page.expiresAt.isAfter(DateTime.now().toUtc())) {
      _revokeTree(ref.value, QueryResultRevocationReason.expired);
      return _denied('result.reference_unavailable');
    }
    final authority = reauthorize;
    if (authority == null ||
        await authority(stored.page, context) is! EngineSuccess<void>) {
      _revokeTree(ref.value, QueryResultRevocationReason.grantChanged);
      return _denied('result.current_authority_unavailable');
    }
    for (final parent in stored.page.parentResults) {
      final result = await resolveCurrentResultPage(parent, context);
      if (result is! EngineSuccess<ResultPageLease>) {
        _revokeTree(ref.value, QueryResultRevocationReason.profileChanged);
        return _denied('result.parent_authority_unavailable');
      }
    }
    context.checkActive();
    return EngineResult.success(stored.page);
  }

  @override
  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final result = await resolveCurrentResultPage(ref, context);
    return result is EngineSuccess<ResultPageLease>
        ? const EngineResult.success(null)
        : EngineResult.failure((result as EngineFailed<ResultPageLease>).failure);
  }

  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) =>
      _revocations.stream.where((event) {
        final owner = _revocationOwners[event.ref.value];
        return owner != null && owner.$1 == context.projectId &&
            owner.$2 == context.principalId && owner.$3 == context.roleId;
      });

  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final stored = _pages[ref.value];
    if (stored == null) return const EngineResult.success(null);
    if (!_matchesContext(stored.page, context)) {
      return _denied('result.reference_unavailable');
    }
    _revokeTree(ref.value, QueryResultRevocationReason.released);
    return const EngineResult.success(null);
  }

  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(
    TransformPlan plan,
    Map<String, List<QueryResultRef>> declaredInputs,
    OperationContext context,
  ) async* {
    context.checkActive();
    if (declaredInputs.isEmpty || plan.schemaVersion != 2 ||
        declaredInputs.length > 64 ||
        declaredInputs.values.any((refs) => refs.length != 1)) {
      yield const EngineResult.failure(EngineFailure(
        code: 'result.derivation_unavailable',
        message: 'Authorized result derivation is unavailable.',
      ));
      return;
    }
    final declared = plan.declaredInputs.toSet();
    final supplied = declaredInputs.keys.toSet();
    final sourceRefs = <String>{
      for (final step in plan.steps)
        for (final reference in step.inputRefs)
          if (reference.kind == TransformInputKind.source) reference.id,
    };
    if (declared.length != plan.declaredInputs.length ||
        declared.length != supplied.length ||
        !declared.containsAll(supplied) ||
        sourceRefs.length != declared.length ||
        !sourceRefs.containsAll(declared)) {
      yield const EngineResult.failure(EngineFailure(
        code: 'result.declared_inputs_mismatch',
        message: 'Authorized result inputs are unavailable.',
      ));
      return;
    }
    final authorizedInputs = <String, ResultPageLease>{};
    ResultReadIntent? inputIntent;
    for (final entry in declaredInputs.entries) {
      final result = await resolveCurrentResultPage(entry.value.single, context);
      if (result is! EngineSuccess<ResultPageLease> ||
          result.value.intent == ResultReadIntent.preview ||
          (inputIntent != null && inputIntent != result.value.intent)) {
        yield const EngineResult.failure(EngineFailure(
          code: 'result.derivation_authority_unavailable',
          message: 'Authorized result inputs are unavailable.',
        ));
        return;
      }
      inputIntent = result.value.intent;
      authorizedInputs[entry.key] = result.value;
    }
    if (authorizedInputs.length != declared.length) {
      yield const EngineResult.failure(EngineFailure(
        code: 'result.declared_inputs_mismatch',
        message: 'Authorized result inputs are unavailable.',
      ));
      return;
    }
    // R2 requires the immutable transform plan ID and revision in registered
    // lineage. The frozen TransformPlan has a revision but no plan ID; do not
    // invent a digest or promote a shape-only plan into a trusted identity.
    yield const EngineResult.failure(EngineFailure(
      code: 'result.transform_plan_identity_unavailable',
      message: 'Authorized result derivation is unavailable.',
    ));
  }

  bool _matchesContext(ResultPageLease page, OperationContext context) {
    final sources = page.schemas.map((item) => item.generation.sourceId!).toSet();
    return context.projectId == page.projectId &&
        context.principalId == page.principalId &&
        context.roleId == page.roleId &&
        context.modelRevision == page.modelRevision &&
        context.sourceScope.toSet().length == context.sourceScope.length &&
        context.sourceScope.toSet().containsAll(sources);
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
    _retainedBytes -= stored.page.page.measuredBytes;
    _revocationOwners[value] = (
      stored.page.projectId,
      stored.page.principalId,
      stored.page.roleId,
    );
    while (_revocationOwners.length > 4096) {
      _revocationOwners.remove(_revocationOwners.keys.first);
    }
    _revocations.add(QueryResultRevocation(
      ref: stored.page.ref,
      reason: reason,
    ));
    for (final parent in stored.page.parentResults) {
      _pages[parent.value]?.children.remove(value);
    }
    for (final child in stored.children.toList()) {
      _revokeTree(child, reason);
    }
  }

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(code: code, message: 'Current query result authority is unavailable.'),
  );
}

final class _StoredPage {
  _StoredPage({required this.page});
  final ResultPageLease page;
  final Set<String> children = <String>{};
}
