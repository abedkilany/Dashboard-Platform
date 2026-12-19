import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// D03-owned typed report registry. Every read revalidates the exact input
/// result, which also rechecks lineage, grants, privacy and transform revision.
final class RegisteredQualityReports {
  RegisteredQualityReports({
    required this.results,
    required this.transformation,
    this.maxEntries = 128,
    this.maxBytes = 16 * 1024 * 1024,
  }) {
    if (maxEntries < 1 || maxEntries > 1024 || maxBytes < 1024) {
      throw ArgumentError('Invalid report capacity.');
    }
  }

  final ErrorAwareQueryResultsPort results;
  final QualityReportTransformationPort transformation;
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
  }) async {
    try {
      context.checkActive();
      final page = await results.resolveCurrentResultPage(input, context);
      if (page is! EngineSuccess<ResultPageLease>) return _failure('qualityReport.inputUnavailable');
      if (page.value.projectId != context.projectId ||
          page.value.principalId != context.principalId ||
          page.value.roleId != context.roleId ||
          columnIds.isEmpty || columnIds.toSet().length != columnIds.length ||
          columnIds.any((id) => !page.value.authorizedColumnIds.contains(id))) {
        return _failure('qualityReport.inputUnavailable');
      }
      final computed = await transformation.profileErrorAware(
        input: page.value.page,
        columnIds: List<ColumnId>.unmodifiable(columnIds),
        context: context,
        maxDistinctValues: maxDistinctValues,
        maxIssueRecords: maxIssueRecords,
      );
      if (computed is! EngineSuccess<QualityReportResult>) {
        return EngineResult<QualityReportRef>.failure(
          (computed as EngineFailed<QualityReportResult>).failure,
        );
      }
      context.checkActive();
      if (await results.revalidateResult(input, context) is! EngineSuccess<void>) {
        return _failure('qualityReport.inputChanged');
      }
      _evictExpired();
      final reportBytes = _measureReport(computed.value);
      final retainedBytes = _reports.values.fold<int>(
        0,
        (total, lease) => total + _measureReport(lease.report),
      );
      if (_reports.length >= maxEntries || reportBytes > maxBytes - retainedBytes) {
        return _failure('qualityReport.capacityExceeded');
      }
      var token = _token();
      while (_reports.containsKey(token)) token = _token();
      var expiry = DateTime.now().toUtc().add(const Duration(minutes: 5));
      if (page.value.expiresAt.isBefore(expiry)) expiry = page.value.expiresAt;
      if (context.deadlineUtc.isBefore(expiry)) expiry = context.deadlineUtc;
      final ref = QualityReportRef(token);
      _reports[token] = RegisteredQualityReportLease(
        ref: ref,
        report: computed.value,
        input: input,
        projectId: page.value.projectId,
        principalId: page.value.principalId,
        roleId: page.value.roleId,
        expiresAt: expiry,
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
    if (await results.revalidateResult(lease.input, context) is! EngineSuccess<void>) {
      _reports.remove(ref.value);
      return _failure('qualityReport.inputChanged');
    }
    context.checkActive();
    if (!identical(_reports[ref.value], lease)) return _failure('qualityReport.referenceUnavailable');
    return EngineResult<RegisteredQualityReportLease>.success(lease);
  }

  void invalidateAll() => _reports.clear();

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

  String _token() => List<int>.generate(24, (_) => _random.nextInt(256))
      .map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  EngineResult<T> _failure<T>(String code) => EngineResult<T>.failure(
    EngineFailure(code: code, message: 'The current quality report is unavailable.'),
  );
}
