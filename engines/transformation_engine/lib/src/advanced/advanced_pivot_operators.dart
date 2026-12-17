import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_aggregators.dart';
import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';
import 'advanced_value_semantics.dart';

abstract final class PivotAdvancedOperators {
  static EngineResult<QueryBatch> pivot(
    QueryBatch input,
    PivotSpec spec,
    OperationContext context,
  ) => AdvancedOperatorSupport.run(input, context, () {
    if (spec.maxPivotColumns <= 0) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Pivot column cap must be positive.',
      );
    }
    final keyIndexes = spec.keyColumnIds
        .map((id) => AdvancedOperatorSupport.columnIndex(input, id))
        .toList();
    final pivotIndex = AdvancedOperatorSupport.columnIndex(
      input,
      spec.pivotColumnId,
    );
    final valueIndex = AdvancedOperatorSupport.columnIndex(
      input,
      spec.valueColumnId,
    );
    if (keyIndexes.toSet().length != keyIndexes.length ||
        keyIndexes.contains(pivotIndex) ||
        keyIndexes.contains(valueIndex) ||
        pivotIndex == valueIndex) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Pivot key, pivot and value columns must be distinct.',
      );
    }
    if (spec.aggregate != null &&
        !const <String>{
          'sum',
          'min',
          'max',
          'countValues',
        }.contains(spec.aggregate)) {
      AdvancedOperatorSupport.fail(
        'D04_OPERATOR_UNSUPPORTED',
        'Pivot aggregate is unsupported.',
      );
    }
    if (spec.aggregate == 'sum' &&
        !const <String>{
          'integer',
          'decimal',
        }.contains(input.columns[valueIndex].logicalType)) {
      AdvancedOperatorSupport.fail(
        'D04_TYPE_MISMATCH',
        'Pivot sum requires an integer or decimal value column.',
      );
    }
    final pivotValues = <String, TypedValue>{};
    for (final row in input.rows) {
      context.checkActive();
      final value = row[pivotIndex];
      pivotValues.putIfAbsent(
        AdvancedValueSemantics.valueIdentity(value),
        () => value,
      );
      if (pivotValues.length > spec.maxPivotColumns) {
        AdvancedOperatorSupport.fail(
          'D04_PIVOT_COLUMN_LIMIT',
          'Pivot output exceeds the configured column limit.',
        );
      }
    }
    final orderedPivotValues = pivotValues.values.toList()
      ..sort(AdvancedValueSemantics.compareValues);
    final groups = <String, PivotAccumulator>{};
    for (final row in input.rows) {
      context.checkActive();
      final key = <TypedValue>[for (final index in keyIndexes) row[index]];
      final groupIdentity = jsonEncode(
        key.map(AdvancedValueSemantics.valueIdentity).toList(),
      );
      final pivotValue = row[pivotIndex];
      final cellIdentity = AdvancedValueSemantics.valueIdentity(pivotValue);
      final group = groups.putIfAbsent(
        groupIdentity,
        () => PivotAccumulator(key),
      );
      final values = group.cells.putIfAbsent(
        cellIdentity,
        () => <TypedValue>[],
      );
      if (values.isNotEmpty && spec.aggregate == null) {
        AdvancedOperatorSupport.fail(
          'D04_PIVOT_DUPLICATE_CELL',
          'Pivot contains a duplicate key and pivot cell.',
        );
      }
      values.add(row[valueIndex]);
    }
    final outputColumns = <QueryColumn>[
      for (final index in keyIndexes) input.columns[index],
      for (final pivotValue in orderedPivotValues)
        QueryColumn(
          id: 'pivot:${input.columns[pivotIndex].id}:${base64Url.encode(utf8.encode(AdvancedValueSemantics.valueIdentity(pivotValue)))}',
          name:
              '${input.columns[pivotIndex].name}=${AdvancedValueSemantics.displayValue(pivotValue)}',
          logicalType: spec.aggregate == 'countValues'
              ? 'integer'
              : input.columns[valueIndex].logicalType,
        ),
    ];
    if (outputColumns.map((column) => column.id).toSet().length !=
            outputColumns.length ||
        outputColumns.map((column) => column.name).toSet().length !=
            outputColumns.length) {
      AdvancedOperatorSupport.fail(
        'D04_DUPLICATE_OUTPUT',
        'Pivot generated duplicate output columns.',
      );
    }
    final orderedGroups = groups.values.toList()
      ..sort(
        (left, right) =>
            AdvancedValueSemantics.compareRows(left.keys, right.keys),
      );
    AdvancedOperatorSupport.checkCellBudget(
      orderedGroups.length,
      outputColumns.length,
      context,
    );
    final rows = <List<TypedValue>>[];
    for (final group in orderedGroups) {
      context.checkActive();
      final output = <TypedValue>[...group.keys];
      for (final pivotValue in orderedPivotValues) {
        final values =
            group.cells[AdvancedValueSemantics.valueIdentity(pivotValue)];
        output.add(
          values == null
              ? const NullValue()
              : AdvancedValueSemantics.aggregateValues(values, spec.aggregate),
        );
      }
      rows.add(output);
    }
    return AdvancedOperatorSupport.batch(
      outputColumns,
      rows,
      input.warnings,
      partial: input.partial,
    );
  });
}
