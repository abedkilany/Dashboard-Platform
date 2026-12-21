import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Safe, stable validation diagnostic for a W1 transformation operation.
final class BasicOperatorFailure implements Exception {
  const BasicOperatorFailure(this.code, {this.rowIndex, this.columnId});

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
    required this.validCount,
    required Map<String, int> errorReasons,
    this.minimum,
    this.maximum,
    this.average,
  }) : errorReasons = Map<String, int>.unmodifiable(errorReasons);

  final ColumnId columnId;
  final int rowCount;
  final int nullCount;
  final int distinctCount;
  final int errorCount;
  final TypedValue? minimum;
  final TypedValue? maximum;
  final DecimalValue? average;

  /// Number of sampled error cells grouped by safe reason code.
  final Map<String, int> errorReasons;
  int get totalCount => rowCount;
  final int validCount;
}

/// A selected error row whose issue cells are masked null placeholders.
final class BasicErrorRow {
  BasicErrorRow({
    required this.rowIndex,
    required List<TypedValue> values,
    required List<BasicRowIssue> issues,
  }) : values = List<TypedValue>.unmodifiable(values),
       issues = List<BasicRowIssue>.unmodifiable(issues);

  final int rowIndex;
  final List<TypedValue> values;
  final List<BasicRowIssue> issues;
}

/// Explicit F025 discovery result. Error markers remain side-channel metadata.
final class BasicErrorDiscoveryReport {
  BasicErrorDiscoveryReport({
    required this.sampled,
    required this.sampleRowCount,
    required this.errorRowCount,
    required List<BasicErrorRow> errorRows,
    required List<BasicRowIssue> issues,
    required Map<String, int> errorReasons,
  }) : errorRows = List<BasicErrorRow>.unmodifiable(errorRows),
       issues = List<BasicRowIssue>.unmodifiable(issues),
       errorReasons = Map<String, int>.unmodifiable(errorReasons);

  /// True means the input was partial or had a continuation cursor.
  final bool sampled;
  final int sampleRowCount;
  final int errorRowCount;
  final List<BasicErrorRow> errorRows;
  final List<BasicRowIssue> issues;
  final Map<String, int> errorReasons;
}

final class BasicQualityReport {
  BasicQualityReport({
    required this.sampled,
    required this.rowCount,
    required List<BasicColumnQuality> columns,
    required List<BasicRowIssue> issues,
    required Map<String, int> errorReasons,
    required this.issuesTruncated,
  }) : columns = List<BasicColumnQuality>.unmodifiable(columns),
       issues = List<BasicRowIssue>.unmodifiable(issues),
       errorReasons = Map<String, int>.unmodifiable(errorReasons);

  /// True when the supplied QueryBatch is partial or has a continuation cursor.
  final bool sampled;
  final int rowCount;
  final List<BasicColumnQuality> columns;
  final List<BasicRowIssue> issues;
  final Map<String, int> errorReasons;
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

/// Immutable boolean predicate for the structured W02-C0.3.0 filter schema.
sealed class BasicPredicate {
  const BasicPredicate();
}

final class BasicPredicateLeaf extends BasicPredicate {
  const BasicPredicateLeaf({
    required this.columnId,
    required this.operatorId,
    this.value,
  });

  final ColumnId columnId;
  final String operatorId;
  final TypedValue? value;
}

final class BasicPredicateAnd extends BasicPredicate {
  BasicPredicateAnd(Iterable<BasicPredicate> arguments)
    : arguments = List<BasicPredicate>.unmodifiable(arguments);

  final List<BasicPredicate> arguments;
}

final class BasicPredicateOr extends BasicPredicate {
  BasicPredicateOr(Iterable<BasicPredicate> arguments)
    : arguments = List<BasicPredicate>.unmodifiable(arguments);

  final List<BasicPredicate> arguments;
}

final class BasicPredicateNot extends BasicPredicate {
  const BasicPredicateNot(this.argument);

  final BasicPredicate argument;
}
