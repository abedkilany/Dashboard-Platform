import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'authorized_derived_result_evaluator.dart';
import 'current_transform_pipeline_resolver.dart';

/// D03-owned typed report registry. Every read revalidates the exact input
/// result, which also rechecks lineage, grants, privacy and transform revision.
final class RegisteredQualityReports {
  RegisteredQualityReports({
    required this.results,
    required this.transformation,
    this.pipelineResolver,
    this.pipelineEvaluator,
    this.authorizeMaterialization,
    this.resolveOutputColumns,
    this.maxEntries = 128,
    this.maxBytes = 16 * 1024 * 1024,
  }) {
    if (maxEntries < 1 || maxEntries > 1024 || maxBytes < 1024) {
      throw ArgumentError('Invalid report capacity.');
    }
  }

  final ErrorAwareQueryResultsPort results;
  final QualityReportTransformationPort transformation;
  final RepositoryCurrentTransformPipelineResolver? pipelineResolver;
  final ErrorAwareTransformationPort? pipelineEvaluator;
  final AuthorizeDerivedMaterialization? authorizeMaterialization;
  final ResolveTransformOutputColumns? resolveOutputColumns;
  final int maxEntries;
  final int maxBytes;
  final Random _random = Random.secure();
  final Map<String, RegisteredQualityReportLease> _reports = {};

  Future<EngineResult<QualityReportRef>> profile({
    required QueryResultRef input,
    required List<ColumnId> columnIds,
    required OperationContext context,
    int? maxDistinctValues,
    int maxIssueRecords = 512,
  }) {
    final columns = List<ColumnId>.unmodifiable(columnIds.take(257));
    return _profile(
      input: input,
      context: context,
      compute: (page) {
        if (columns.isEmpty ||
            columns.length > 256 ||
            columns.toSet().length != columns.length ||
            columns.any((id) => !page.authorizedColumnIds.contains(id))) {
          return Future.value(_failure('qualityReport.inputUnavailable'));
        }
        return transformation.profileErrorAware(
          input: page.page,
          columnIds: columns,
          context: context,
          maxDistinctValues: maxDistinctValues,
          maxIssueRecords: maxIssueRecords,
        );
      },
    );
  }

  /// Runs a persisted row pipeline ending in a typed profile. The stored
  /// revision and original input result are rechecked on report resolution.
  Future<EngineResult<QualityReportRef>> profilePipeline({
    required TransformPlanIdentity identity,
    required QueryResultRef input,
    required OperationContext context,
  }) => _profile(
    input: input,
    context: context,
    identity: identity,
    compute: (page) async {
      final evaluator = pipelineEvaluator;
      final plan = await _currentPlan(identity, context);
      if (evaluator == null ||
          plan == null ||
          plan.declaredInputs.length != 1 ||
          plan.steps.isEmpty) {
        return _failure('qualityReport.pipelineUnavailable');
      }
      final finalStep = plan.steps.last;
      final prefixSteps = plan.steps
          .take(plan.steps.length - 1)
          .toList(growable: false);
      final sourceId = plan.declaredInputs.single;
      if (finalStep.operator != 'profile' ||
          finalStep.inputRefs.length != 1 ||
          prefixSteps.any((step) => step.operator == 'profile')) {
        return _failure('qualityReport.pipelineUnavailable');
      }
      final reference = finalStep.inputRefs.single;
      final binding = prefixSteps.isEmpty
          ? reference.kind == TransformInputKind.source &&
                reference.id == sourceId
          : reference.kind == TransformInputKind.step &&
                reference.id == prefixSteps.last.id;
      if (!binding) return _failure('qualityReport.pipelineUnavailable');

      var reportInput = page.page;
      var allowedColumns = page.authorizedColumnIds;
      if (prefixSteps.isNotEmpty) {
        final prefix = TransformPlan(
          schemaVersion: 2,
          revision: plan.revision,
          declaredInputs: plan.declaredInputs,
          steps: prefixSteps,
        );
        ErrorAwareResultPage? output;
        await for (final result in evaluator.evaluateErrorAware(prefix, {
          sourceId: page.page,
        }, context)) {
          if (output != null ||
              result is! EngineSuccess<ErrorAwareResultPage>) {
            return _failure('qualityReport.pipelineUnavailable');
          }
          output = result.value;
        }
        if (output == null || (!page.page.complete && output.complete)) {
          return _failure('qualityReport.pipelineUnavailable');
        }
        final outputColumns = output.maskedBatchForErrorAwareProcessing.columns;
        final allIds = outputColumns.map((column) => column.id).toSet();
        if (!allowedColumns.containsAll(allIds)) {
          final expected = await resolveOutputColumns?.call(prefix, {
            sourceId: page.page.maskedBatchForErrorAwareProcessing.columns,
          }, context);
          if (!matchTransformOutputColumns(outputColumns, expected)) {
            return _failure('qualityReport.pipelineUnavailable');
          }
        }
        allowedColumns = allIds;
        reportInput = output;
      }

      final defaults = reportInput.maskedBatchForErrorAwareProcessing.columns;
      final fields = finalStep.structuredArgs;
      final columnArg = fields['columnIds'];
      final columns = columnArg == null
          ? defaults.map((column) => column.id).toList(growable: false)
          : columnArg is ListTransformArgument
          ? columnArg.values
                .map(
                  (argument) =>
                      argument is ScalarTransformArgument &&
                          argument.value is TextValue
                      ? (argument.value as TextValue).value
                      : '',
                )
                .toList(growable: false)
          : const <String>[];
      final maxDistinct = _policyInteger(fields['maxDistinctValues']);
      final maxIssues = _policyInteger(fields['maxIssueRecords']);
      if (columns.isEmpty ||
          columns.length > 256 ||
          columns.toSet().length != columns.length ||
          columns.any((id) => !allowedColumns.contains(id)) ||
          fields.keys.any(
            (key) => !const {
              'columnIds',
              'maxDistinctValues',
              'maxIssueRecords',
            }.contains(key),
          ) ||
          (fields.containsKey('maxDistinctValues') && maxDistinct == null) ||
          (fields.containsKey('maxIssueRecords') && maxIssues == null)) {
        return _failure('qualityReport.pipelineUnavailable');
      }
      return await transformation.profileErrorAware(
        input: reportInput,
        columnIds: columns,
        context: context,
        maxDistinctValues: maxDistinct,
        maxIssueRecords: maxIssues ?? 512,
      );
    },
  );

  static int? _policyInteger(TransformArgument? value) => switch (value) {
    ScalarTransformArgument(value: IntegerValue(:final value)) => value,
    _ => null,
  };

  Future<TransformPlan?> _currentPlan(
    TransformPlanIdentity identity,
    OperationContext context,
  ) async {
    final result = await pipelineResolver?.resolve(
      identity.pipelineId,
      expectedRevision: identity.revision,
      context: context,
    );
    return result is EngineSuccess<StoredTransformPipeline> &&
            result.value.identity.schemaVersion == identity.schemaVersion
        ? result.value.plan
        : null;
  }

  Future<EngineResult<QualityReportRef>> _profile({
    required QueryResultRef input,
    required OperationContext context,
    required Future<EngineResult<QualityReportResult>> Function(ResultPageLease)
    compute,
    TransformPlanIdentity? identity,
  }) async {
    try {
      context.checkActive();
      final page = await results.resolveCurrentResultPage(input, context);
      if (page is! EngineSuccess<ResultPageLease> ||
          page.value.projectId != context.projectId ||
          page.value.principalId != context.principalId ||
          page.value.roleId != context.roleId ||
          !await _canMaterialize(page.value, context)) {
        return _failure('qualityReport.inputUnavailable');
      }
      context.checkActive();
      final computed = await compute(page.value);
      if (computed is! EngineSuccess<QualityReportResult>) {
        return EngineResult<QualityReportRef>.failure(
          (computed as EngineFailed<QualityReportResult>).failure,
        );
      }
      context.checkActive();
      if (await results.revalidateResult(input, context)
              is! EngineSuccess<void> ||
          !await _canMaterialize(page.value, context) ||
          (identity != null && await _currentPlan(identity, context) == null)) {
        return _failure('qualityReport.inputChanged');
      }
      _evictExpired();
      final reportBytes = _measureReport(computed.value);
      final retainedBytes = _reports.values.fold<int>(
        0,
        (total, lease) => total + _measureReport(lease.report),
      );
      if (_reports.length >= maxEntries ||
          reportBytes > maxBytes - retainedBytes) {
        return _failure('qualityReport.capacityExceeded');
      }
      var token = _token();
      while (_reports.containsKey(token)) token = _token();
      var expiry = DateTime.now().toUtc().add(const Duration(minutes: 5));
      if (page.value.expiresAt.isBefore(expiry)) expiry = page.value.expiresAt;
      if (context.deadlineUtc.isBefore(expiry)) expiry = context.deadlineUtc;
      if (!expiry.isAfter(DateTime.now().toUtc()))
        return _failure('qualityReport.inputChanged');
      final ref = QualityReportRef(token);
      _reports[token] = RegisteredQualityReportLease(
        ref: ref,
        report: computed.value,
        input: input,
        projectId: page.value.projectId,
        principalId: page.value.principalId,
        roleId: page.value.roleId,
        expiresAt: expiry,
        transformIdentity: identity,
      );
      return EngineResult<QualityReportRef>.success(ref);
    } on OperationCancelled {
      return _failure('qualityReport.cancelled');
    } on OperationDeadlineExceeded {
      return _failure('qualityReport.deadlineExceeded');
    } on Object {
      return _failure('qualityReport.unavailable');
    }
  }

  Future<EngineResult<RegisteredQualityReportLease>> resolveCurrent(
    QualityReportRef ref,
    OperationContext context,
  ) async {
    context.checkActive();
    final lease = _reports[ref.value];
    if (lease == null ||
        lease.projectId != context.projectId ||
        lease.principalId != context.principalId ||
        lease.roleId != context.roleId) {
      return _failure('qualityReport.referenceUnavailable');
    }
    if (!lease.expiresAt.isAfter(DateTime.now().toUtc())) {
      _reports.remove(ref.value);
      return _failure('qualityReport.referenceUnavailable');
    }
    final identity = lease.transformIdentity;
    final page = await results.resolveCurrentResultPage(lease.input, context);
    if (page is! EngineSuccess<ResultPageLease> ||
        !await _canMaterialize(page.value, context) ||
        (identity != null && await _currentPlan(identity, context) == null)) {
      _reports.remove(ref.value);
      return _failure('qualityReport.inputChanged');
    }
    context.checkActive();
    if (!identical(_reports[ref.value], lease) ||
        !lease.expiresAt.isAfter(DateTime.now().toUtc())) {
      return _failure('qualityReport.referenceUnavailable');
    }
    return EngineResult<RegisteredQualityReportLease>.success(lease);
  }

  void invalidateAll() => _reports.clear();

  Future<bool> _canMaterialize(
    ResultPageLease page,
    OperationContext context,
  ) async {
    final authorize = authorizeMaterialization;
    return authorize == null ||
        await authorize(page.schemas, context) is EngineSuccess<void>;
  }

  void _evictExpired() {
    final now = DateTime.now().toUtc();
    _reports.removeWhere((_, lease) => !lease.expiresAt.isAfter(now));
  }

  int _measureReport(QualityReportResult report) {
    var bytes = 128;
    for (final column in report.columns) {
      bytes += 128 + column.columnId.length * 3;
      for (final entry in column.errorReasons.entries) {
        bytes += entry.key.length * 3 + 16;
      }
      for (final value in <TypedValue?>[
        column.minimum,
        column.maximum,
        column.average,
      ]) {
        if (value is DecimalValue) bytes += value.value.length * 3;
        if (value is IntegerValue) bytes += value.value.toString().length * 3;
      }
    }
    for (final issue in report.issues) {
      bytes += 64 + issue.columnId.length * 3 + issue.code.length * 3;
    }
    for (final reason in report.errorReasons.entries) {
      bytes += reason.key.length * 3 + 16;
    }
    return bytes;
  }

  String _token() => List<int>.generate(
    24,
    (_) => _random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  EngineResult<T> _failure<T>(String code) => EngineResult<T>.failure(
    EngineFailure(
      code: code,
      message: 'The current quality report is unavailable.',
    ),
  );
}
