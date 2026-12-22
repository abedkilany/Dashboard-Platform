import 'package:dashboard_contracts/dashboard_contracts.dart';

enum MissingSplitPart { nullValue, emptyText, error }

enum CombineNullPolicy { propagate, empty, skip }

enum JoinKind { inner, left, full, right }

final class OutputColumnSpec {
  const OutputColumnSpec({
    required this.id,
    required this.name,
    required this.logicalType,
    this.nullable = true,
  });

  final String id;
  final String name;
  final String logicalType;
  final bool nullable;
}

final class SplitColumnSpec {
  const SplitColumnSpec({
    required this.sourceColumnId,
    required this.delimiter,
    required this.outputs,
    this.missingPart = MissingSplitPart.nullValue,
    this.trimWhitespace = false,
    this.removeSource = false,
    this.remainderOutputIndex,
  });

  final String sourceColumnId;
  final String delimiter;
  final List<OutputColumnSpec> outputs;
  final MissingSplitPart missingPart;
  final bool trimWhitespace;
  final bool removeSource;
  final int? remainderOutputIndex;
}

final class CombineColumnsSpec {
  const CombineColumnsSpec({
    required this.sourceColumnIds,
    required this.output,
    required this.delimiter,
    this.nullPolicy = CombineNullPolicy.propagate,
    this.removeSources = false,
  });

  final List<String> sourceColumnIds;
  final OutputColumnSpec output;
  final String delimiter;
  final CombineNullPolicy nullPolicy;
  final bool removeSources;
}

enum TextComparison { ordinal, caseInsensitive }

final class ReplaceValueSpec {
  const ReplaceValueSpec({
    required this.columnId,
    required this.match,
    required this.replacement,
    this.textComparison = TextComparison.ordinal,
  });

  final String columnId;
  final TypedValue match;
  final TypedValue replacement;
  final TextComparison textComparison;
}

final class GroupAggregateSpec {
  const GroupAggregateSpec({
    required this.output,
    required this.operation,
    this.sourceColumnId,
  });

  final OutputColumnSpec output;
  final String operation;
  final String? sourceColumnId;
}

final class GroupSpec {
  const GroupSpec({
    required this.keyColumnIds,
    required this.aggregates,
    this.maxGroups,
  });

  final List<String> keyColumnIds;
  final List<GroupAggregateSpec> aggregates;
  final int? maxGroups;
}

final class NestedJoinSpec {
  const NestedJoinSpec({
    required this.leftKeyIds,
    required this.rightKeyIds,
    required this.kind,
    required this.maxOutputRows,
    this.nullsEqual = false,
    this.maxFanoutPerLeftRow = 1000,
    this.rightNamePrefix = 'right.',
  });

  final List<String> leftKeyIds;
  final List<String> rightKeyIds;
  final JoinKind kind;
  final int maxOutputRows;
  final bool nullsEqual;
  final int maxFanoutPerLeftRow;
  final String rightNamePrefix;
}

final class AppendSpec {
  const AppendSpec({required this.inputs});
  final List<QueryBatch> inputs;
}

final class PivotSpec {
  const PivotSpec({
    required this.keyColumnIds,
    required this.pivotColumnId,
    required this.valueColumnId,
    required this.maxPivotColumns,
    this.aggregate,
    this.pivotValues,
  });

  final List<String> keyColumnIds;
  final String pivotColumnId;
  final String valueColumnId;
  final int maxPivotColumns;
  final String? aggregate;

  /// Optional declared pivot categories. When omitted, categories are inferred
  /// from input rows and sorted using typed value ordering.
  final List<TypedValue>? pivotValues;
}

final class UnpivotSpec {
  const UnpivotSpec({
    required this.keyColumnIds,
    required this.valueColumnIds,
    required this.attributeOutput,
    required this.valueOutput,
    this.includeNulls = true,
  });

  final List<String> keyColumnIds;
  final List<String> valueColumnIds;
  final OutputColumnSpec attributeOutput;
  final OutputColumnSpec valueOutput;
  final bool includeNulls;
}
