import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Safe, stable validation diagnostic for a W1 transformation operation.
final class BasicOperatorFailure implements Exception {
  const BasicOperatorFailure(
    this.code, {
    this.rowIndex,
    this.columnId,
  });

  final String code;
  final int? rowIndex;
  final ColumnId? columnId;

  @override
  String toString() => 'BasicOperatorFailure($code)';
}

/// A data error never contains the source cell value.
final class BasicRowIssue {
  const BasicRowIssue({
    required this.rowIndex,
    required this.columnId,
    required this.code,
  });

  final int rowIndex;
  final ColumnId columnId;
  final String code;
}

final class BasicColumnQuality {
  BasicColumnQuality({
    required this.columnId,
    required this.rowCount,
    required this.nullCount,
    required this.distinctCount,
    required this.errorCount,
  });

  final ColumnId columnId;
  final int rowCount;
  final int nullCount;
  final int distinctCount;
  final int errorCount;
}

final class BasicQualityReport {
  BasicQualityReport({
    required this.sampled,
    required this.rowCount,
    required List<BasicColumnQuality> columns,
    required List<BasicRowIssue> issues,
    required this.issuesTruncated,
  }) : columns = List<BasicColumnQuality>.unmodifiable(columns),
       issues = List<BasicRowIssue>.unmodifiable(issues);

  /// True when the supplied QueryBatch is partial; counts are then sample-only.
  final bool sampled;
  final int rowCount;
  final List<BasicColumnQuality> columns;
  final List<BasicRowIssue> issues;
  final bool issuesTruncated;
}

final class BasicSortKey {
  const BasicSortKey({
    required this.columnId,
    required this.ascending,
    required this.nullsFirst,
  });

  final ColumnId columnId;
  final bool ascending;
  final bool nullsFirst;
}

final class BasicColumnConversion {
  const BasicColumnConversion({
    required this.columnId,
    required this.targetType,
    this.precision,
    this.scale,
  });

  final ColumnId columnId;
  final String targetType;
  final int? precision;
  final int? scale;
}

final class BasicFilter {
  const BasicFilter({
    required this.columnId,
    required this.operatorId,
    this.value,
  });

  final ColumnId columnId;
  final String operatorId;
  final TypedValue? value;
}
