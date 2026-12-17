import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';
import 'advanced_aggregators.dart';
import 'advanced_value_semantics.dart';
import 'advanced_budget_support.dart';

abstract final class PivotAdvancedOperators {
  static EngineResult<QueryBatch> pivot(
    QueryBatch input,
    PivotSpec spec,
    OperationContext context,
  ) =>
      AdvancedOperatorSupport.run(input, context, () {
        if (spec.maxPivotColumns <= 0) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Pivot column cap must be positive.');
        }
        final keyIndexes = spec.keyColumnIds.map((id) => AdvancedOperatorSupport.columnIndex(input, id)).toList();
        final pivotIndex = AdvancedOperatorSupport.columnIndex(input, spec.pivotColumnId);
        final valueIndex = AdvancedOperatorSupport.columnIndex(input, spec.valueColumnId);
        if (keyIndexes.toSet().length != keyIndexes.length ||
            keyIndexes.contains(pivotIndex) ||
            keyIndexes.contains(valueIndex) ||
            pivotIndex == valueIndex) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Pivot key, pivot and value columns must be distinct.');
        }
        if (spec.aggregate != null &&
            !const <String>{'sum', 'min', 'max', 'countValues'}.contains(spec.aggregate)) {
          AdvancedOperatorSupport.fail('D04_OPERATOR_UNSUPPORTED', 'Pivot aggregate is unsupported.');
        }
        if (spec.aggregate == 'sum' &&
            !const <String>{'integer', 'decimal'}.contains(input.columns[valueIndex].logicalType)) {
          AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Pivot sum requires an integer or decimal value column.');
        }
        final pivotValues = <String, TypedValue>{};
        for (final row in input.rows) {
          context.checkActive();
          final value = row[pivotIndex];
          pivotValues.putIfAbsent(AdvancedValueSemantics.valueIdentity(value), () => value);
          if (pivotValues.length > spec.maxPivotColumns) {
            AdvancedOperatorSupport.fail('D04_PIVOT_COLUMN_LIMIT', 'Pivot output exceeds the configured column limit.');
          }
        }
        final orderedPivotValues = pivotValues.values.toList()..sort(AdvancedValueSemantics.compareValues);
        final groups = <String, PivotAccumulator>{};
        for (final row in input.rows) {
          context.checkActive();
          final key = <TypedValue>[for (final index in keyIndexes) row[index]];
          final groupIdentity = jsonEncode(key.map(AdvancedValueSemantics.valueIdentity).toList());
          final pivotValue = row[pivotIndex];
          final cellIdentity = AdvancedValueSemantics.valueIdentity(pivotValue);
          final group = groups.putIfAbsent(groupIdentity, () => PivotAccumulator(key));
          final values = group.cells.putIfAbsent(cellIdentity, () => <TypedValue>[]);
          if (values.isNotEmpty && spec.aggregate == null) {
            AdvancedOperatorSupport.fail('D04_PIVOT_DUPLICATE_CELL', 'Pivot contains a duplicate key and pivot cell.');
          }
          values.add(row[valueIndex]);
        }
        final outputColumns = <QueryColumn>[
          for (final index in keyIndexes) input.columns[index],
          for (final pivotValue in orderedPivotValues)
            QueryColumn(
              id: 'pivot:${input.columns[pivotIndex].id}:${base64Url.encode(utf8.encode(AdvancedValueSemantics.valueIdentity(pivotValue)))}',
              name: '${input.columns[pivotIndex].name}=${AdvancedValueSemantics.displayValue(pivotValue)}',
              logicalType: spec.aggregate == 'countValues'
                  ? 'integer'
                  : input.columns[valueIndex].logicalType,
            ),
        ];
        if (outputColumns.map((column) => column.id).toSet().length != outputColumns.length ||
            outputColumns.map((column) => column.name).toSet().length != outputColumns.length) {
          AdvancedOperatorSupport.fail('D04_DUPLICATE_OUTPUT', 'Pivot generated duplicate output columns.');
        }
        final orderedGroups = groups.values.toList()
          ..sort((left, right) => AdvancedValueSemantics.compareRows(left.keys, right.keys));
        AdvancedOperatorSupport.checkCellBudget(orderedGroups.length, outputColumns.length, context);
        final rows = <List<TypedValue>>[];
        for (final group in orderedGroups) {
          context.checkActive();
          final output = <TypedValue>[...group.keys];
          for (final pivotValue in orderedPivotValues) {
            final values = group.cells[AdvancedValueSemantics.valueIdentity(pivotValue)];
            output.add(values == null ? const NullValue() : AdvancedValueSemantics.aggregateValues(values, spec.aggregate));
          }
          rows.add(output);
        }
        return AdvancedOperatorSupport.batch(outputColumns, rows, input.warnings, partial: input.partial);
      });

  static EngineResult<QueryBatch> unpivot(
    QueryBatch input,
    UnpivotSpec spec,
    OperationContext context,
  ) =>
      AdvancedOperatorSupport.run(input, context, () {
        if (spec.valueColumnIds.isEmpty) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Unpivot requires value columns.');
        }
        final keyIndexes = spec.keyColumnIds.map((id) => AdvancedOperatorSupport.columnIndex(input, id)).toList();
        final valueIndexes = spec.valueColumnIds.map((id) => AdvancedOperatorSupport.columnIndex(input, id)).toList();
        if (keyIndexes.toSet().length != keyIndexes.length ||
            valueIndexes.toSet().length != valueIndexes.length ||
            keyIndexes.toSet().intersection(valueIndexes.toSet()).isNotEmpty) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Unpivot key and value columns must be distinct.');
        }
        final outputs = <OutputColumnSpec>[spec.attributeOutput, spec.valueOutput];
        AdvancedOperatorSupport.validateOutputColumns(input.columns, outputs, valueIndexes.toSet());
        if (spec.attributeOutput.logicalType != 'text') {
          AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Unpivot attribute output must have text type.');
        }
        final firstValueType = input.columns[valueIndexes.first].logicalType;
        if (valueIndexes.any((index) => input.columns[index].logicalType != firstValueType) ||
            spec.valueOutput.logicalType != firstValueType) {
          AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Unpivot value columns must share the declared output type.');
        }
        var outputRowCount = 0;
        for (final row in input.rows) {
          context.checkActive();
          outputRowCount += valueIndexes.where((index) => spec.includeNulls || row[index] is! NullValue).length;
          if (outputRowCount > AdvancedBudgetSupport.effectiveMaxRows(context, null)) {
            AdvancedOperatorSupport.fail('D04_BUDGET_EXCEEDED', 'Unpivot output exceeds the configured row limit.');
          }
        }
        final columns = <QueryColumn>[
          for (final index in keyIndexes) input.columns[index],
          QueryColumn(
            id: spec.attributeOutput.id,
            name: spec.attributeOutput.name,
            logicalType: spec.attributeOutput.logicalType,
            nullable: spec.attributeOutput.nullable,
          ),
          QueryColumn(
            id: spec.valueOutput.id,
            name: spec.valueOutput.name,
            logicalType: spec.valueOutput.logicalType,
            nullable: spec.valueOutput.nullable,
          ),
        ];
        AdvancedOperatorSupport.checkCellBudget(outputRowCount, columns.length, context);
        final rows = <List<TypedValue>>[];
        for (final row in input.rows) {
          context.checkActive();
          for (final index in valueIndexes) {
            final value = row[index];
            if (!spec.includeNulls && value is NullValue) continue;
            rows.add(<TypedValue>[
              for (final keyIndex in keyIndexes) row[keyIndex],
              TextValue(input.columns[index].name),
              value,
            ]);
          }
        }
        return AdvancedOperatorSupport.batch(columns, rows, input.warnings, partial: input.partial);
      });


}
