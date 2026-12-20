import '../operation/operation_context.dart';
import 'authorized_result_contracts.dart';
import 'engine_contract.dart';
import 'engine_port_types.dart';
import 'error_aware_result_contracts.dart';

final RegExp _safeQualityCode = RegExp(r'^[a-z][a-z0-9_.]{0,127}$');

/// One bounded column profile. Counts describe the observed rows only; when
/// [QualityReportResult.sampled] is true, none of them claim full-source totals.
final class QualityColumnReport {
  QualityColumnReport({
    required this.columnId,
    required this.rowCount,
    required this.nullCount,
    required this.distinctCount,
    required this.errorCount,
    required this.validCount,
    required Map<String, int> errorReasons,
    TypedValue? minimum,
    TypedValue? maximum,
    DecimalValue? average,
  }) : minimum = minimum,
       maximum = maximum,
       average = average,
       errorReasons = Map<String, int>.unmodifiable(errorReasons) {
    if (columnId.isEmpty ||
        columnId.length > 4096 ||
        columnId.contains('\u0000') ||
        rowCount < 0 ||
        rowCount > ErrorAwareResultPage.maxRows ||
        nullCount < 0 ||
        nullCount > rowCount ||
        distinctCount < 0 ||
        distinctCount > rowCount ||
        errorCount < 0 ||
        errorCount > rowCount ||
        this.validCount < 0 ||
        this.validCount > rowCount - nullCount ||
        (minimum == null) != (maximum == null) ||
        (minimum == null) != (average == null) ||
        (minimum != null && !QualityReportResult._isNumeric(minimum)) ||
        (maximum != null && !QualityReportResult._isNumeric(maximum)) ||
        (minimum != null &&
            QualityReportResult._compareNumeric(minimum, maximum!) > 0) ||
        (average != null &&
            (average.value.length > 512 ||
                !RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]{1,18})?$')
                    .hasMatch(average.value))) ||
        this.errorReasons.length > 64 ||
        this.errorReasons.entries.any(
          (entry) =>
              !_safeQualityCode.hasMatch(entry.key) ||
              entry.value < 0 ||
              entry.value > ErrorAwareResultPage.maxRows,
        ) ||
        this.errorReasons.values.fold<int>(0, (sum, count) => sum + count) !=
            errorCount) {
      throw ArgumentError('Invalid typed quality column report.');
    }
  }

  final ColumnId columnId;
  final int rowCount;
  int get totalCount => rowCount;
  final int validCount;
  final int nullCount;
  final int distinctCount;
  final int errorCount;

  /// Valid numeric values only; null for non-numeric columns or no numeric rows.
  final TypedValue? minimum;
  final TypedValue? maximum;

  /// Exact decimal average rounded to 18 places using round-half-even.
  final DecimalValue? average;
  final Map<String, int> errorReasons;
}

/// Redacted sampled error evidence. Cell contents and provider messages never
/// enter a quality report.
final class QualityReportIssue {
  const QualityReportIssue({
    required this.rowIndex,
    required this.columnId,
    required this.code,
  });

  final int rowIndex;
  final ColumnId columnId;
  final String code;
}

/// Typed F033 result. `sampled` is true whenever an upstream page was partial
/// or had a continuation cursor; observed counts must not be presented as
/// exact totals in that case.
final class QualityReportResult {
  QualityReportResult({
    required this.sampled,
    required this.observedRowCount,
    required List<QualityColumnReport> columns,
    required List<QualityReportIssue> issues,
    required Map<String, int> errorReasons,
    required this.issuesTruncated,
  }) : columns = List<QualityColumnReport>.unmodifiable(columns),
       issues = List<QualityReportIssue>.unmodifiable(issues) {
    final seenIssues = <(int, String, String)>{};
    if (observedRowCount < 0 ||
        observedRowCount > ErrorAwareResultPage.maxRows ||
        this.columns.isEmpty ||
        this.columns.length > ErrorAwareResultPage.maxColumns ||
        this.columns.map((column) => column.columnId).toSet().length !=
            this.columns.length ||
        this.columns.any((column) => column.rowCount != observedRowCount) ||
        this.issues.length > 512 ||
        this.issues.any(
          (issue) =>
              issue.rowIndex < 0 ||
              issue.rowIndex >= observedRowCount ||
              !this.columns.any(
                (column) => column.columnId == issue.columnId,
              ) ||
              !_safeQualityCode.hasMatch(issue.code) ||
              !seenIssues.add((issue.rowIndex, issue.columnId, issue.code)),
        ) ||
        errorReasons.length > 64 ||
        errorReasons.entries.any(
          (entry) =>
              !_safeQualityCode.hasMatch(entry.key) ||
              entry.value < 0 ||
              entry.value >
                  ErrorAwareResultPage.maxRows *
                      ErrorAwareResultPage.maxColumns,
        )) {
      throw ArgumentError('Invalid typed quality report.');
    }
    this.errorReasons = Map<String, int>.unmodifiable(errorReasons);
  }

  static bool _isNumeric(TypedValue value) =>
      value is IntegerValue ||
      value is DecimalValue &&
          RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$').hasMatch(value.value);

  static int _compareNumeric(TypedValue left, TypedValue right) {
    (BigInt, int) parts(TypedValue value) {
      if (value is IntegerValue) return (BigInt.from(value.value), 0);
      final raw = (value as DecimalValue).value;
      final match = RegExp(r'^(-?)(\d+)(?:\.(\d+))?$').firstMatch(raw)!;
      final fraction = match.group(3) ?? '';
      return (
        BigInt.parse('${match.group(1)}${match.group(2)}$fraction'),
        fraction.length,
      );
    }

    final a = parts(left);
    final b = parts(right);
    final scale = a.$2 > b.$2 ? a.$2 : b.$2;
    final power = BigInt.from(10);
    return (a.$1 * power.pow(scale - a.$2)).compareTo(
      b.$1 * power.pow(scale - b.$2),
    );
  }

  final bool sampled;
  final int observedRowCount;
  final List<QualityColumnReport> columns;
  final List<QualityReportIssue> issues;
  late final Map<String, int> errorReasons;
  final bool issuesTruncated;
}

final class QualityReportRef {
  QualityReportRef(this.value) {
    if (value.length < 16 ||
        value.length > 128 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
      throw ArgumentError('Invalid quality report reference.');
    }
  }
  final String value;
}

/// Typed D03 registration. The source result remains the authority and exact
/// lineage anchor; the quality report is never serialized as a query page.
final class RegisteredQualityReportLease {
  RegisteredQualityReportLease({
    required this.ref,
    required this.report,
    required this.input,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.expiresAt,
    this.transformIdentity,
  });
  final QualityReportRef ref;
  final QualityReportResult report;
  final QueryResultRef input;
  final String projectId;
  final String principalId;
  final String? roleId;
  final DateTime expiresAt;
  final TransformPlanIdentity? transformIdentity;
}

/// D04's typed F033 boundary. D03 owns input authorization and derived-result
/// lineage; this port computes only from a resolved error-aware input page.
abstract interface class QualityReportTransformationPort {
  Future<EngineResult<QualityReportResult>> profileErrorAware({
    required ErrorAwareResultPage input,
    required List<ColumnId> columnIds,
    required OperationContext context,
    int? maxDistinctValues,
    int maxIssueRecords = 512,
  });
}
