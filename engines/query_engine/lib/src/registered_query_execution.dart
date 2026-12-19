import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';
import 'registered_query_execution_checks.dart';
import 'trusted_query_plan_registry.dart';

/// Immutable query binding recovered from the trusted plan registry. The
/// adapter must never construct this from untrusted UI plan fields.
typedef RegisteredQueryExecutionBinding = RegisteredQueryPlanBinding;
typedef ResolveRegisteredExecutionBinding = Future<
  EngineResult<RegisteredQueryExecutionBinding>
> Function(AuthorizedPlan plan, OperationContext context);

/// Injected D02 adapter. It must resolve the B01 frame and execute exactly
/// one requested page using this child context and PageRequest.
typedef ExecuteProviderPage = Stream<EngineResult<QueryBatch>> Function(
  SessionRef session,
  AuthorizedPlan plan,
  PageRequest page,
  OperationContext context,
);

typedef RegisterCurrentQueryPage = Future<
  EngineResult<QueryResultRef>
> Function(ResultPageLease page, OperationContext context);

typedef RecordQueryExecutionDiagnostic = Future<void> Function({
  required Duration elapsed,
  required bool succeeded,
  required OperationContext context,
});

/// Bounded single-page B01 executor. All production I/O is injected through
/// the provider adapter and current-authority resolver.
final class RegisteredQueryExecution {
  RegisteredQueryExecution({
    required this.planRegistry,
    required this.authorityResolver,
    required this.resolveFrame,
    required this.executeProviderPage,
    this.recordDiagnostic,
    this.maxPageBytes = 1024 * 1024,
  }) {
    if (maxPageBytes < 1 || maxPageBytes > 1024 * 1024) {
      throw ArgumentError('Provider page byte bound must be 1 MiB or less.');
    }
  }

  final TrustedQueryPlanRegistry planRegistry;
  final CurrentQueryAuthorityResolver authorityResolver;
  final ResolveProviderExecuteFrame resolveFrame;
  final ExecuteProviderPage executeProviderPage;
  final RecordQueryExecutionDiagnostic? recordDiagnostic;
  final int maxPageBytes;
  final Random _random = Random.secure();
  final RegisteredQueryExecutionChecks _checks = const RegisteredQueryExecutionChecks();

  Stream<EngineResult<QueryResultRef>> execute(
    AuthorizedPlan plan,
    OperationContext parentContext,
    RegisterCurrentQueryPage registerPage,
  ) async* {
    final stopwatch = Stopwatch();
    var succeeded = false;
    try {
      parentContext.checkActive();
      final resolved = await resolveBinding(plan, parentContext);
      if (resolved is! EngineSuccess<RegisteredQueryExecutionBinding>) {
        yield _denied('query.execution_binding_unavailable');
        return;
      }
      final binding = resolved.value;
      if (!_checks.validBinding(binding, parentContext) ||
          binding.page.cursor != null || binding.page.limit < 1 ||
          binding.page.limit > 1000) {
        yield _denied('query.execution_binding_denied');
        return;
      }
      final requestId = _newRequestId();
      final context = _childContext(
        parentContext, requestId, binding.authority.grants, binding.page.limit,
      );
      final before = await _reauthorize(binding, context);
      if (before is! EngineSuccess<CurrentQueryAuthority> ||
          !_checks.sameAuthority(binding.authority, before.value)) {
        yield _denied('query.current_authority_unavailable');
        return;
      }
      final frame = await resolveFrame(binding.session, plan, binding.page, context);
      if (frame is! EngineSuccess<ContractPayload> ||
          !_checks.validFrame(frame.value, context, binding, plan, maxPageBytes)) {
        yield _denied('query.execute_frame_denied');
        return;
      }
      context.checkActive();
      stopwatch.start();
      QueryBatch? batch;
      await for (final result in executeProviderPage(
        binding.session, plan, binding.page, context,
      )) {
        context.checkActive();
        if (result is! EngineSuccess<QueryBatch> || batch != null) {
          yield _denied('query.provider_page_denied');
          return;
        }
        batch = result.value;
      }
      if (batch == null || batch.continuation != null) {
        yield _denied('query.provider_page_incomplete');
        return;
      }
      stopwatch.stop();
      final measuredPage = ErrorAwareResultPage(maskedBatch: batch, issues: const []);
      final byteBudget = parentContext.budget == null
          ? maxPageBytes
          : min(maxPageBytes, parentContext.budget!.maxBytes);
      final rowBudget = parentContext.budget == null
          ? binding.page.limit
          : min(binding.page.limit, parentContext.budget!.maxRows);
      if (batch.rows.length > rowBudget || measuredPage.measuredBytes > byteBudget ||
          !_checks.matchesProjection(batch, binding.plan.projection)) {
        yield _denied('query.provider_page_bounds');
        return;
      }
      final after = await _reauthorize(binding, context);
      if (after is! EngineSuccess<CurrentQueryAuthority> ||
          !_checks.sameAuthority(binding.authority, after.value)) {
        yield _denied('query.current_authority_changed');
        return;
      }
      context.checkActive();
      final schema = binding.authority.schema;
      final leaseExpiry = _leaseExpiry(context, binding.authority.grants);
      final lease = ResultPageLease(
        ref: QueryResultRef(_newReference()),
        requestId: parentContext.requestId,
        projectId: context.projectId!,
        principalId: context.principalId!,
        roleId: context.roleId,
        modelRevision: context.modelRevision!,
        intent: ResultReadIntent.query,
        schemas: [ResultSchemaProvenance(
          session: binding.session,
          generation: binding.generation,
          databaseId: binding.databaseId,
          schemaRevision: schema.revision,
          schemaFingerprint: schema.fingerprint,
          privacy: binding.authority.privacy,
          grants: binding.authority.grants.map((grant) => grant.ref).toList(),
        )],
        authorizedColumnIds: binding.plan.projection.toSet(),
        parentResults: const [],
        page: measuredPage,
        expiresAt: leaseExpiry,
        executionId: _newReference(),
        queryPlanIdentity: QueryPlanIdentity(
          planId: binding.planIdentity,
          revision: binding.plan.revision,
          schemaFingerprint: schema.fingerprint,
        ),
      );
      final registered = await registerPage(lease, context);
      if (registered is! EngineSuccess<QueryResultRef>) {
        yield EngineResult.failure(
          (registered as EngineFailed<QueryResultRef>).failure,
        );
        return;
      }
      succeeded = true;
      yield EngineResult.success(registered.value);
    } on Object {
      yield _denied('query.execution_denied');
    } finally {
      if (stopwatch.isRunning) stopwatch.stop();
      try {
        await recordDiagnostic?.call(
          elapsed: stopwatch.elapsed,
          succeeded: succeeded,
          context: parentContext,
        );
      } on Object {
        // Diagnostics are observational and cannot change query authority.
      }
    }
  }

  Future<EngineResult<RegisteredQueryExecutionBinding>> resolveBinding(
    AuthorizedPlan plan,
    OperationContext context,
  ) => planRegistry.resolveExecutionBinding(
    authorized: plan,
    authorityResolver: authorityResolver,
    context: context,
  );

  Future<EngineResult<void>> reauthorizeResultIdentity({
    required ResultPageLease page,
    required OperationContext context,
    required bool requireBoundPlan,
  }) async {
    final identity = page.queryPlanIdentity;
    if (identity == null || !planRegistry.hasPlanIdentity(identity)) {
      return requireBoundPlan
          ? _denied('query.plan_identity_unavailable')
          : const EngineResult.success(null);
    }
    return planRegistry.resolveCurrentIdentity(
      identity: identity,
      page: page,
      authorityResolver: authorityResolver,
      context: context,
    );
  }

  Future<EngineResult<CurrentQueryAuthority>> _reauthorize(
    RegisteredQueryExecutionBinding binding,
    OperationContext context,
  ) => authorityResolver.authorizeAndResolve(
    session: binding.session,
    generation: binding.generation,
    databaseId: binding.databaseId,
    tableIds: binding.tableIds,
    scopes: [
      RequiredScope(schemaVersion: 1,
        resource: SecurityResource(kind: ReadPermissionOperations.sourceResource,
            id: binding.generation.sourceId!),
        operations: const [ReadPermissionOperations.catalogRead]),
      RequiredScope(schemaVersion: 1,
        resource: SecurityResource(kind: ReadPermissionOperations.databaseResource,
            id: binding.databaseId),
        operations: const [ReadPermissionOperations.catalogRead]),
      for (final table in binding.tableIds)
        RequiredScope(schemaVersion: 1,
          resource: SecurityResource(kind: ReadPermissionOperations.tableResource,
              id: table),
          operations: const [ReadPermissionOperations.queryRead]),
    ],
    expectedGrants: binding.authority.grants,
    context: context,
  );

  OperationContext _childContext(
    OperationContext parent,
    String requestId,
    List<PermissionGrantSnapshot> grants,
    int requestedRows,
  ) {
    var deadline = parent.deadlineUtc;
    final budget = parent.budget;
    final requestedTimeout = budget?.timeout ?? const Duration(seconds: 30);
    final timeout = requestedTimeout > const Duration(seconds: 30)
        ? const Duration(seconds: 30)
        : requestedTimeout;
    final budgetDeadline = DateTime.now().toUtc().add(timeout);
    if (budgetDeadline.isBefore(deadline)) deadline = budgetDeadline;
    for (final grant in grants) {
      if (grant.expiresAt.isBefore(deadline)) deadline = grant.expiresAt;
    }
    final remainingMillis = deadline.difference(DateTime.now().toUtc()).inMilliseconds;
    final effectiveTimeout = Duration(
      milliseconds: max(1, min(timeout.inMilliseconds, remainingMillis)),
    );
    final childBudget = ExecutionBudget(
      maxRows: budget == null
          ? min(requestedRows, 1000)
          : min(min(budget.maxRows, 1000), requestedRows),
      maxBytes: budget == null ? maxPageBytes : min(budget.maxBytes, maxPageBytes),
      timeout: effectiveTimeout,
      maxConcurrency: budget?.maxConcurrency ?? 1,
    );
    return OperationContext(
        correlationId: parent.correlationId,
        requestId: requestId,
        cancellation: parent.cancellation,
        deadline: deadline,
        projectId: parent.projectId,
        principalId: parent.principalId,
        roleId: parent.roleId,
        sourceScope: List<String>.unmodifiable(parent.sourceScope),
        budget: childBudget,
        modelRevision: parent.modelRevision,
      );
  }

  DateTime _leaseExpiry(OperationContext context,
      List<PermissionGrantSnapshot> grants) {
    var expiry = DateTime.now().toUtc().add(const Duration(seconds: 30));
    if (context.deadlineUtc.isBefore(expiry)) expiry = context.deadlineUtc;
    for (final grant in grants) {
      if (grant.expiresAt.isBefore(expiry)) expiry = grant.expiresAt;
    }
    return expiry;
  }

  String _newRequestId() => 'q-${_newReference()}';

  String _newReference() => base64UrlEncode(
    List<int>.generate(32, (_) => _random.nextInt(256)),
  ).replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(code: code, message: 'Current query execution authority is unavailable.'),
  );
}
