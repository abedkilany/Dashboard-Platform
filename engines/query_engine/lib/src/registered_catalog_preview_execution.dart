import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'query_plan_snapshot.dart';
import 'registered_catalog_preview.dart';
import 'registered_query_execution.dart';
import 'trusted_query_plan_registry.dart';

/// Executes exactly one registered B02 preview page under its original
/// preview grant. Provider cursors are exchanged for single-use app cursors.
final class RegisteredCatalogPreviewExecution {
  RegisteredCatalogPreviewExecution({
    required this.previews,
    required this.resolveFrame,
    required this.executeProviderPage,
    this.maxPageBytes = 1024 * 1024,
  }) {
    if (maxPageBytes < 1 || maxPageBytes > 1024 * 1024) {
      throw ArgumentError('Preview page byte bound must be 1 MiB or less.');
    }
  }

  final RegisteredCatalogPreviews previews;
  final ResolveProviderExecuteFrame resolveFrame;
  final ExecuteProviderPage executeProviderPage;
  final int maxPageBytes;
  final Random _random = Random.secure();

  Stream<EngineResult<QueryResultRef>> execute(
    AuthorizedPlan plan,
    OperationContext parentContext,
    RegisterCurrentQueryPage registerPreviewPage, {
    RevokeCurrentQueryPage? revokePreviewPage,
  }) async* {
    String? pendingContinuation;
    QueryResultRef? registeredRef;
    var transferred = false;
    try {
      parentContext.checkActive();
      if (parentContext.projectId == null ||
          parentContext.principalId == null ||
          parentContext.modelRevision == null) {
        yield _denied('preview.execution_context_invalid');
        return;
      }
      final initial = await previews.resolveProviderBinding(
        plan,
        parentContext,
      );
      if (initial is! EngineSuccess<RegisteredQueryPlanBinding>) {
        yield EngineResult<QueryResultRef>.failure(
          (initial as EngineFailed<RegisteredQueryPlanBinding>).failure,
        );
        return;
      }
      final binding = initial.value;
      if (binding.intent != RegisteredQueryPlanIntent.preview ||
          binding.page.limit < 1 ||
          binding.page.limit != binding.plan.limit ||
          binding.page.limit > 1000 ||
          binding.tableIds.length != 1) {
        yield _denied('preview.execution_binding_invalid');
        return;
      }
      final resolvedPage = await previews.resolveExecutionPage(
        plan,
        parentContext,
      );
      if (resolvedPage is! EngineSuccess<RegisteredCatalogPreviewPage>) {
        yield _denied('preview.execution_page_unavailable');
        return;
      }
      final pageBinding = resolvedPage.value;
      final page = pageBinding.page;
      if (page.limit != binding.plan.limit ||
          pageBinding.pageOrdinal < 0 ||
          pageBinding.pageOrdinal > 255 ||
          (pageBinding.pageOrdinal == 0 &&
              pageBinding.requestedCursor != null) ||
          (pageBinding.pageOrdinal > 0 &&
              (pageBinding.requestedCursor == null ||
                  !_validCursor(pageBinding.requestedCursor!)))) {
        yield _denied('preview.execution_page_invalid');
        return;
      }
      final context = _childContext(
        parentContext,
        page.limit,
        binding.authority.grants,
      );
      final frame = await resolveFrame(binding.session, plan, page, context);
      if (frame is! EngineSuccess<ContractPayload> ||
          !_validPreviewFrame(frame.value, context, binding, page)) {
        yield _denied('preview.execute_frame_denied');
        return;
      }

      QueryBatch? batch;
      final providerResults =
          executeProviderPage(binding.session, plan, page, context).timeout(
            context.budget!.timeout,
            onTimeout: (sink) => sink.addError(
              TimeoutException('Provider preview page exceeded its deadline.'),
            ),
          );
      await for (final result in providerResults) {
        context.checkActive();
        if (result is! EngineSuccess<QueryBatch> || batch != null) {
          yield _denied('preview.provider_page_denied');
          return;
        }
        batch = result.value;
      }
      context.checkActive();
      if (batch == null ||
          (batch.continuation != null &&
              (!_validProviderCursor(batch.continuation!) ||
                  !batch.partial ||
                  batch.rows.length != page.limit)) ||
          (batch.partial &&
              batch.continuation == null &&
              !batch.warnings.contains('query_limit_reached')) ||
          (batch.partial && batch.rows.isEmpty) ||
          batch.rows.length > page.limit ||
          batch.columns.length != binding.plan.projection.length ||
          !List<bool>.generate(
            batch.columns.length,
            (index) =>
                batch!.columns[index].id == binding.plan.projection[index],
          ).every((same) => same)) {
        yield _denied('preview.provider_page_invalid');
        return;
      }
      final current = await previews.resolveProviderBinding(plan, context);
      if (current is! EngineSuccess<RegisteredQueryPlanBinding> ||
          !_sameBinding(binding, current.value)) {
        yield _denied('preview.current_authority_changed');
        return;
      }
      final nextCursor = batch.continuation;
      String? appCursor;
      if (nextCursor != null) {
        final issued = await previews.registerContinuation(
          plan: plan,
          providerCursor: nextCursor,
          context: context,
        );
        if (issued is! EngineSuccess<String>) {
          yield _denied('preview.continuation_denied');
          return;
        }
        appCursor = issued.value;
        pendingContinuation = appCursor;
      }
      final visibleBatch = appCursor == null
          ? batch
          : QueryBatch(
              columns: batch.columns,
              rows: batch.rows,
              continuation: appCursor,
              partial: batch.partial,
              warnings: batch.warnings,
            );
      final resultPage = ErrorAwareResultPage(
        maskedBatch: visibleBatch,
        issues: const <ResultCellIssue>[],
      );
      final byteBudget = parentContext.budget == null
          ? maxPageBytes
          : min(maxPageBytes, parentContext.budget!.maxBytes);
      if (resultPage.measuredBytes > byteBudget) {
        if (appCursor != null) previews.invalidateContinuation(appCursor);
        pendingContinuation = null;
        yield _denied('preview.provider_page_bounds');
        return;
      }

      final schema = binding.authority.schema;
      var leaseExpiry = _leaseExpiry(parentContext, binding.authority.grants);
      if (pageBinding.expiresAt.isBefore(leaseExpiry)) {
        leaseExpiry = pageBinding.expiresAt;
      }
      if (!leaseExpiry.isAfter(DateTime.now().toUtc())) {
        if (appCursor != null) previews.invalidateContinuation(appCursor);
        pendingContinuation = null;
        yield _denied('preview.expired');
        return;
      }
      final lease = ResultPageLease(
        ref: QueryResultRef(_newReference()),
        requestId: parentContext.requestId,
        projectId: parentContext.projectId!,
        principalId: parentContext.principalId!,
        roleId: parentContext.roleId,
        modelRevision: parentContext.modelRevision!,
        intent: ResultReadIntent.preview,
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
        page: resultPage,
        expiresAt: leaseExpiry,
        executionId: pageBinding.executionId,
        pageOrdinal: pageBinding.pageOrdinal,
        requestedCursor: pageBinding.requestedCursor,
        queryPlanIdentity: QueryPlanIdentity(
          planId: binding.planIdentity,
          revision: binding.plan.revision,
          schemaFingerprint: schema.fingerprint,
        ),
      );
      registeredRef = lease.ref;
      final registered = await registerPreviewPage(lease, parentContext);
      if (registered is! EngineSuccess<QueryResultRef>) {
        if (appCursor != null) previews.invalidateContinuation(appCursor);
        pendingContinuation = null;
        yield EngineResult<QueryResultRef>.failure(
          (registered as EngineFailed<QueryResultRef>).failure,
        );
        return;
      }
      final registeredValue = registered.value;
      registeredRef = registeredValue;
      parentContext.checkActive();
      if (registeredValue.value != lease.ref.value) {
        if (revokePreviewPage != null) {
          await revokePreviewPage(registeredValue, parentContext);
        }
        registeredRef = lease.ref;
        if (appCursor != null) previews.invalidateContinuation(appCursor);
        pendingContinuation = null;
        yield _denied('preview.registration_reference_mismatch');
        return;
      }
      final afterRegistration = await previews.resolveProviderBinding(
        plan,
        parentContext,
      );
      if (afterRegistration is! EngineSuccess<RegisteredQueryPlanBinding> ||
          !_sameBinding(binding, afterRegistration.value)) {
        if (appCursor != null) previews.invalidateContinuation(appCursor);
        pendingContinuation = null;
        yield _denied('preview.current_authority_changed');
        return;
      }
      parentContext.checkActive();
      pendingContinuation = null;
      transferred = true;
      yield EngineResult<QueryResultRef>.success(registeredValue);
    } on OperationCancelled {
      if (pendingContinuation != null) {
        previews.invalidateContinuation(pendingContinuation);
      }
      yield _denied('operation.cancelled');
    } on OperationDeadlineExceeded {
      if (pendingContinuation != null) {
        previews.invalidateContinuation(pendingContinuation);
      }
      yield _denied('operation.deadline');
    } on TimeoutException {
      if (pendingContinuation != null) {
        previews.invalidateContinuation(pendingContinuation);
      }
      yield _denied('preview.provider_timeout');
    } on Object {
      if (pendingContinuation != null) {
        previews.invalidateContinuation(pendingContinuation);
      }
      yield _denied('preview.execution_denied');
    } finally {
      if (!transferred && registeredRef != null && revokePreviewPage != null) {
        await revokePreviewPage(registeredRef, parentContext);
      }
    }
  }

  bool _validPreviewFrame(
    ContractPayload frame,
    OperationContext context,
    RegisteredQueryPlanBinding binding,
    PageRequest page,
  ) {
    if (frame.schemaVersion != 1 ||
        frame.fields['requestId'] != context.requestId ||
        frame.fields['operation'] != 'execute' ||
        frame.fields['payload'] is! Map) {
      return false;
    }
    final payload = frame.fields['payload']! as Map;
    final scopes = payload['grantScopes'];
    return payload['planId'] == binding.planIdentity &&
        payload['limit'] == binding.plan.limit &&
        payload['page'] is Map &&
        (payload['page'] as Map)['limit'] == page.limit &&
        (payload['page'] as Map)['cursor'] == page.cursor &&
        scopes is List &&
        scopes.length == 1 &&
        scopes.single is Map &&
        ((scopes.single as Map)['operations'] is List) &&
        (((scopes.single as Map)['operations'] as List).length == 1) &&
        (((scopes.single as Map)['operations'] as List).single ==
            'preview.read');
  }

  bool _sameBinding(
    RegisteredQueryPlanBinding left,
    RegisteredQueryPlanBinding right,
  ) =>
      left.planIdentity == right.planIdentity &&
      left.session.value == right.session.value &&
      left.generation == right.generation &&
      left.page.limit == right.page.limit &&
      left.page.cursor == right.page.cursor &&
      left.authority.schema.revision == right.authority.schema.revision &&
      left.authority.schema.fingerprint == right.authority.schema.fingerprint &&
      left.authority.privacy.generation == right.authority.privacy.generation &&
      left.authority.privacy.label == right.authority.privacy.label &&
      left.authority.privacy.policyRevision ==
          right.authority.privacy.policyRevision &&
      left.authority.privacy.labelRevision ==
          right.authority.privacy.labelRevision &&
      left.authority.privacy.purposeId == right.authority.privacy.purposeId &&
      left.authority.privacy.audienceId == right.authority.privacy.audienceId &&
      left.authority.privacy.evidenceId == right.authority.privacy.evidenceId &&
      left.authority.grants.length == right.authority.grants.length &&
      List<bool>.generate(
        left.authority.grants.length,
        (index) =>
            left.authority.grants[index].ref.value ==
                right.authority.grants[index].ref.value &&
            left.authority.grants[index].grantRevision ==
                right.authority.grants[index].grantRevision &&
            left.authority.grants[index].policyRevision ==
                right.authority.grants[index].policyRevision &&
            left.authority.grants[index].expiresAt ==
                right.authority.grants[index].expiresAt,
      ).every((same) => same);

  OperationContext _childContext(
    OperationContext parent,
    int requestedRows,
    List<PermissionGrantSnapshot> grants,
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
    final remainingMs = deadline
        .difference(DateTime.now().toUtc())
        .inMilliseconds;
    final operationBudget = ExecutionBudget(
      maxRows: budget == null
          ? requestedRows
          : min(requestedRows, budget.maxRows),
      maxBytes: budget == null
          ? maxPageBytes
          : min(maxPageBytes, budget.maxBytes),
      timeout: Duration(
        milliseconds: max(1, min(timeout.inMilliseconds, remainingMs)),
      ),
      maxConcurrency: budget?.maxConcurrency ?? 1,
    );
    return OperationContext(
      correlationId: parent.correlationId,
      requestId: 'pv-${_newReference()}',
      cancellation: parent.cancellation,
      deadline: deadline,
      projectId: parent.projectId,
      principalId: parent.principalId,
      roleId: parent.roleId,
      sourceScope: List<String>.unmodifiable(parent.sourceScope),
      budget: operationBudget,
      modelRevision: parent.modelRevision,
    );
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

  bool _validCursor(String cursor) =>
      cursor.length == 43 && RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(cursor);

  bool _validProviderCursor(String cursor) =>
      cursor.isNotEmpty && cursor.length <= 2048 && !cursor.contains('\u0000');

  String _newReference() =>
      base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');

  EngineResult<QueryResultRef> _denied(String code) =>
      EngineResult<QueryResultRef>.failure(
        EngineFailure(
          code: code,
          message: 'Current catalog preview authority is unavailable.',
        ),
      );
}
