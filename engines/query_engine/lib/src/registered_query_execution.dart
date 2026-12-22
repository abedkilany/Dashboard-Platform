import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';
import 'registered_query_execution_checks.dart';
import 'trusted_query_plan_registry.dart';

/// Immutable query binding recovered from the trusted plan registry. The
/// adapter must never construct this from untrusted UI plan fields.
typedef RegisteredQueryExecutionBinding = RegisteredQueryPlanBinding;
typedef ResolveRegisteredExecutionBinding =
    Future<EngineResult<RegisteredQueryExecutionBinding>> Function(
      AuthorizedPlan plan,
      OperationContext context,
    );

/// Injected D02 adapter. It must resolve the B01 frame and execute exactly
/// one requested page using this child context and PageRequest.
typedef ExecuteProviderPage = Stream<EngineResult<QueryBatch>> Function(
  SessionRef session,
  AuthorizedPlan plan,
  PageRequest page,
  OperationContext context,
);

typedef RegisterCurrentQueryPage =
    Future<EngineResult<QueryResultRef>> Function(
      ResultPageLease page,
      OperationContext context,
    );

typedef RevokeCurrentQueryPage = Future<void> Function(
  QueryResultRef ref,
  OperationContext context,
);

typedef RecordQueryExecutionDiagnostic = Future<void> Function({
  required Duration elapsed,
  required bool succeeded,
  required OperationContext context,
});

typedef InvalidateRegisteredQueryCache = Future<void> Function({
  required RegisteredQueryExecutionBinding binding,
  required OperationContext context,
});

/// Optional read-through cache boundary for one complete single-page query.
/// Implementations must key every security and data identity component and
/// reauthorize on both lookup and insertion. The executor never trusts a
/// cache result beyond the exact registered plan binding supplied here.
abstract interface class RegisteredQueryExecutionCache {
  Future<QueryBatch?> lookup({
    required RegisteredQueryExecutionBinding binding,
    required OperationContext context,
  });

  Future<void> store({
    required RegisteredQueryExecutionBinding binding,
    required QueryBatch batch,
    required OperationContext context,
  });
}

/// Bounded B01 executor. Provider cursors stay inside this execution and each
/// result page is registered as one lease in the same immutable page chain.
final class RegisteredQueryExecution {
  RegisteredQueryExecution({
    required this.planRegistry,
    required this.authorityResolver,
    required this.resolveFrame,
    required this.executeProviderPage,
    this.cache,
    this.invalidateCache,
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
  final RegisteredQueryExecutionCache? cache;

  /// Refresh uses this authority-scoped invalidation before provider I/O.
  /// When a cache is configured, a refresh fails closed if invalidation is
  /// not wired; otherwise an older value could be served after refresh fails.
  final InvalidateRegisteredQueryCache? invalidateCache;
  final RecordQueryExecutionDiagnostic? recordDiagnostic;
  final int maxPageBytes;
  final Random _random = Random.secure();
  final RegisteredQueryExecutionChecks _checks =
      const RegisteredQueryExecutionChecks();

  Stream<EngineResult<QueryResultRef>> execute(
    AuthorizedPlan plan,
    OperationContext parentContext,
    RegisterCurrentQueryPage registerPage, {
    RevokeCurrentQueryPage? revokePage,
    bool forceRefresh = false,
  }) async* {
    final stopwatch = Stopwatch();
    var succeeded = false;
    final registeredRefs = <QueryResultRef>[];
    final deliveredRefs = <String>{};
    try {
      parentContext.checkActive();
      if (parentContext.projectId == null ||
          parentContext.principalId == null ||
          parentContext.modelRevision == null) {
        yield _denied('query.execution_context_invalid');
        return;
      }
      final resolved = await resolveBinding(plan, parentContext);
      if (resolved is! EngineSuccess<RegisteredQueryExecutionBinding>) {
        yield _denied('query.execution_binding_unavailable');
        return;
      }
      final binding = resolved.value;
      if (!_checks.validBinding(binding, parentContext) ||
          binding.page.cursor != null ||
          binding.page.limit < 1 ||
          binding.page.limit > 1000 ||
          binding.plan.limit < binding.page.limit ||
          binding.plan.limit > 1000) {
        yield _denied('query.execution_binding_denied');
        return;
      }

      final rowBudget = parentContext.budget == null
          ? binding.plan.limit
          : min(binding.plan.limit, parentContext.budget!.maxRows);
      final byteBudget = parentContext.budget == null
          ? maxPageBytes
          : min(maxPageBytes, parentContext.budget!.maxBytes);
      if (rowBudget < binding.page.limit || byteBudget < 1) {
        yield _denied('query.execution_budget_exceeded');
        return;
      }

      stopwatch.start();
      final queryCache = cache;
      if (forceRefresh && queryCache != null) {
        final invalidate = invalidateCache;
        if (invalidate == null) {
          yield _denied('query.refresh_invalidation_unavailable');
          return;
        }
        await invalidate(binding: binding, context: parentContext);
        final current = await _reauthorize(binding, parentContext);
        if (current is! EngineSuccess<CurrentQueryAuthority> ||
            !_checks.sameAuthority(binding.authority, current.value)) {
          yield _denied('query.current_authority_changed');
          return;
        }
      }
      if (queryCache != null && !forceRefresh) {
        final cached = await queryCache.lookup(
          binding: binding,
          context: parentContext,
        );
        if (cached != null) {
          final measuredPage = ErrorAwareResultPage(
            maskedBatch: cached,
            issues: const <ResultCellIssue>[],
          );
          if (cached.partial ||
              cached.continuation != null ||
              cached.rows.length > binding.page.limit ||
              cached.rows.length > rowBudget ||
              (binding.foldedGroupOverflowGuard != null &&
                  cached.rows.length >
                      binding.foldedGroupOverflowGuard!.maxGroups) ||
              !_checks.matchesProjection(cached, binding.plan.projection) ||
              measuredPage.measuredBytes > byteBudget) {
            yield _denied('query.cache_entry_invalid');
            return;
          }
          final current = await _reauthorize(binding, parentContext);
          if (current is! EngineSuccess<CurrentQueryAuthority> ||
              !_checks.sameAuthority(binding.authority, current.value)) {
            yield _denied('query.current_authority_changed');
            return;
          }
          final lease = _leasePage(
            binding: binding,
            page: measuredPage,
            context: parentContext,
            executionId: _newReference(),
            pageOrdinal: 0,
            requestedCursor: null,
          );
          final registered = await registerPage(lease, parentContext);
          if (registered is! EngineSuccess<QueryResultRef>) {
            yield EngineResult<QueryResultRef>.failure(
              (registered as EngineFailed<QueryResultRef>).failure,
            );
            return;
          }
          registeredRefs.add(registered.value);
          succeeded = true;
          deliveredRefs.add(registered.value.value);
          yield EngineResult<QueryResultRef>.success(registered.value);
          return;
        }
      }

      final pages = <ResultPageLease>[];
      final seenCursors = <String>{};
      final executionId = _newReference();
      String? cursor;
      var totalRows = 0;
      var totalBytes = 0;
      List<QueryColumn>? firstColumns;
      for (var ordinal = 0; ordinal < 256; ordinal++) {
        final pageRequest = PageRequest(
          limit: binding.page.limit,
          cursor: cursor,
        );
        final context = _childContext(
          parentContext,
          _newRequestId(),
          binding.authority.grants,
          binding.plan.limit,
        );
        final before = await _reauthorize(binding, context);
        if (before is! EngineSuccess<CurrentQueryAuthority> ||
            !_checks.sameAuthority(binding.authority, before.value)) {
          yield _denied('query.current_authority_unavailable');
          return;
        }
        final frame = await resolveFrame(
          binding.session,
          plan,
          pageRequest,
          context,
        );
        if (frame is! EngineSuccess<ContractPayload> ||
            !_checks.validFrame(
              frame.value,
              context,
              binding,
              plan,
              maxPageBytes,
              pageRequest: pageRequest,
            )) {
          yield _denied('query.execute_frame_denied');
          return;
        }
        context.checkActive();
        QueryBatch? batch;
        final providerIterator = StreamIterator<EngineResult<QueryBatch>>(
          executeProviderPage(
            binding.session,
            plan,
            pageRequest,
            context,
          ),
        );
        try {
          while (await _moveProviderPage(providerIterator, context)) {
            final result = providerIterator.current;
            if (result is EngineFailed<QueryBatch> &&
                result.failure.code == 'operation_timeout') {
              yield _denied('query.operation_timeout');
              return;
            }
            context.checkActive();
            if (result is! EngineSuccess<QueryBatch> || batch != null) {
              yield _denied('query.provider_page_denied');
              return;
            }
            batch = result.value;
          }
        } finally {
          await _cancelProviderPage(providerIterator);
        }
        if (batch == null) {
          yield _denied('query.provider_page_incomplete');
          return;
        }
        if (binding.foldedGroupOverflowGuard != null &&
            batch.rows.length > binding.foldedGroupOverflowGuard!.maxGroups) {
          yield _denied('query.folded_group_limit_exceeded');
          return;
        }
        if ((batch.continuation != null &&
                (!batch.partial || batch.rows.length != pageRequest.limit)) ||
            (batch.partial &&
                batch.continuation == null &&
                !batch.warnings.contains('query_limit_reached')) ||
            (batch.partial && batch.rows.isEmpty) ||
            !_checks.matchesProjection(batch, binding.plan.projection)) {
          yield _denied('query.provider_page_incomplete');
          return;
        }
        final measuredPage = ErrorAwareResultPage(
          maskedBatch: batch,
          issues: const <ResultCellIssue>[],
        );
        if (measuredPage.measuredBytes > byteBudget ||
            totalRows > rowBudget - batch.rows.length ||
            totalBytes > byteBudget - measuredPage.measuredBytes ||
            (firstColumns != null &&
                !_sameColumns(firstColumns, batch.columns))) {
          yield _denied('query.provider_page_bounds');
          return;
        }
        firstColumns ??= List<QueryColumn>.unmodifiable(batch.columns);
        totalRows += batch.rows.length;
        totalBytes += measuredPage.measuredBytes;

        final after = await _reauthorize(binding, context);
        if (after is! EngineSuccess<CurrentQueryAuthority> ||
            !_checks.sameAuthority(binding.authority, after.value)) {
          yield _denied('query.current_authority_changed');
          return;
        }
        context.checkActive();
        pages.add(
          _leasePage(
            binding: binding,
            page: measuredPage,
            context: parentContext,
            executionId: executionId,
            pageOrdinal: ordinal,
            requestedCursor: cursor,
          ),
        );
        final next = batch.continuation;
        if (next == null) {
          if (queryCache != null && ordinal == 0 && !batch.partial) {
            await queryCache.store(
              binding: binding,
              batch: batch,
              context: parentContext,
            );
          }
          break;
        }
        if (totalRows >= rowBudget ||
            !seenCursors.add(next) ||
            ordinal == 255) {
          yield _denied('query.provider_cursor_invalid');
          return;
        }
        cursor = next;
      }
      stopwatch.stop();
      for (final lease in pages) {
        final registered = await registerPage(lease, parentContext);
        if (registered is! EngineSuccess<QueryResultRef>) {
          yield EngineResult<QueryResultRef>.failure(
            (registered as EngineFailed<QueryResultRef>).failure,
          );
          return;
        }
        registeredRefs.add(registered.value);
      }
      succeeded = true;
      for (final ref in registeredRefs) {
        deliveredRefs.add(ref.value);
        yield EngineResult<QueryResultRef>.success(ref);
      }
    } on OperationDeadlineExceeded {
      yield _denied('query.operation_timeout');
    } on OperationCancelled {
      yield _denied('query.operation_cancelled');
    } on Object {
      yield _denied('query.execution_denied');
    } finally {
      if (revokePage != null) {
        for (final ref in registeredRefs.where(
          (ref) => !deliveredRefs.contains(ref.value),
        )) {
          try {
            await revokePage(ref, parentContext);
          } on Object {
            // Failed execution must not keep a partially published page chain.
          }
        }
      }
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

  bool _sameColumns(List<QueryColumn> left, List<QueryColumn> right) =>
      left.length == right.length &&
      List<bool>.generate(
        left.length,
        (index) =>
            left[index].id == right[index].id &&
            left[index].name == right[index].name &&
            left[index].logicalType == right[index].logicalType &&
            left[index].nullable == right[index].nullable,
      ).every((same) => same);

  ResultPageLease _leasePage({
    required RegisteredQueryExecutionBinding binding,
    required ErrorAwareResultPage page,
    required OperationContext context,
    required String executionId,
    required int pageOrdinal,
    required String? requestedCursor,
  }) {
    final schema = binding.authority.schema;
    return ResultPageLease(
      ref: QueryResultRef(_newReference()),
      requestId: context.requestId,
      projectId: context.projectId!,
      principalId: context.principalId!,
      roleId: context.roleId,
      modelRevision: context.modelRevision!,
      intent: ResultReadIntent.query,
      schemas: <ResultSchemaProvenance>[
        ResultSchemaProvenance(
          session: binding.session,
          generation: binding.generation,
          databaseId: binding.databaseId,
          schemaRevision: schema.revision,
          schemaFingerprint: schema.fingerprint,
          privacy: binding.authority.privacy,
          grants: binding.authority.grants.map((grant) => grant.ref).toList(),
        ),
      ],
      authorizedColumnIds: binding.plan.projection.toSet(),
      parentResults: const <QueryResultRef>[],
      page: page,
      expiresAt: _leaseExpiry(context, binding.authority.grants),
      executionId: executionId,
      pageOrdinal: pageOrdinal,
      requestedCursor: requestedCursor,
      queryPlanIdentity: QueryPlanIdentity(
        planId: binding.planIdentity,
        revision: binding.plan.revision,
        schemaFingerprint: schema.fingerprint,
      ),
    );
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
      RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(
          kind: ReadPermissionOperations.sourceResource,
          id: binding.generation.sourceId!,
        ),
        operations: const [ReadPermissionOperations.catalogRead],
      ),
      RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(
          kind: ReadPermissionOperations.databaseResource,
          id: binding.databaseId,
        ),
        operations: const [ReadPermissionOperations.catalogRead],
      ),
      for (final table in binding.tableIds)
        RequiredScope(
          schemaVersion: 1,
          resource: SecurityResource(
            kind: ReadPermissionOperations.tableResource,
            id: table,
          ),
          operations: const [ReadPermissionOperations.queryRead],
        ),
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
    final childBudget = ExecutionBudget(
      maxRows: budget == null
          ? min(requestedRows, 1000)
          : min(min(budget.maxRows, 1000), requestedRows),
      maxBytes: budget == null
          ? maxPageBytes
          : min(budget.maxBytes, maxPageBytes),
      // Keep this plan-bound budget stable across provider pages. The host
      // derives the per-request timeout from the absolute deadline; changing
      // timeoutMs between pages would change D02's immutable cursor binding.
      timeout: timeout,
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

  Future<bool> _moveProviderPage(
    StreamIterator<EngineResult<QueryBatch>> iterator,
    OperationContext context,
  ) async {
    context.checkActive();
    final timeout = context.budget?.timeout ?? const Duration(seconds: 30);
    final watch = Stopwatch()..start();
    final queryRemaining = timeout - watch.elapsed;
    final operationRemaining = context.deadlineUtc.difference(
      DateTime.now().toUtc(),
    );
    if (queryRemaining <= Duration.zero ||
        operationRemaining <= Duration.zero) {
      context.checkActive();
      throw const OperationDeadlineExceeded();
    }
    final remaining = operationRemaining < queryRemaining
        ? operationRemaining
        : queryRemaining;
    final operationDeadlineFirst = operationRemaining <= queryRemaining;
    final interrupted = Completer<void>();
    void wake() {
      if (!interrupted.isCompleted) interrupted.complete();
    }

    context.cancellation.addListener(wake);
    final timer = Timer(remaining, wake);
    try {
      return await Future.any<bool>([
        iterator.moveNext(),
        interrupted.future.then((_) {
          context.checkActive();
          if (operationDeadlineFirst) context.checkActive();
          throw const OperationDeadlineExceeded();
        }),
      ]);
    } finally {
      timer.cancel();
      context.cancellation.removeListener(wake);
    }
  }

  Future<void> _cancelProviderPage(
    StreamIterator<EngineResult<QueryBatch>> iterator,
  ) async {
    try {
      await iterator.cancel().timeout(const Duration(milliseconds: 250));
    } on TimeoutException {
      // Provider transports own their hard-close path if cancellation stalls.
    }
  }

  DateTime _leaseExpiry(
    OperationContext context,
    List<PermissionGrantSnapshot> grants,
  ) {
    var expiry = DateTime.now().toUtc().add(const Duration(seconds: 30));
    if (context.deadlineUtc.isBefore(expiry)) expiry = context.deadlineUtc;
    for (final grant in grants) {
      if (grant.expiresAt.isBefore(expiry)) expiry = grant.expiresAt;
    }
    return expiry;
  }

  String _newRequestId() => 'q-${_newReference()}';

  String _newReference() =>
      base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(
      code: code,
      message: 'Current query execution authority is unavailable.',
    ),
  );
}
