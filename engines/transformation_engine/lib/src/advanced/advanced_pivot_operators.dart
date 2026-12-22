import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_aggregators.dart';
import 'advanced_budget_support.dart';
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
    var workingBytes = 0;
    if (spec.pivotValues != null) {
      if (spec.pivotValues!.length > spec.maxPivotColumns) {
        AdvancedOperatorSupport.fail(
          'D04_PIVOT_COLUMN_LIMIT',
          'Declared pivot values exceed the configured column limit.',
        );
      }
      final pivotColumn = input.columns[pivotIndex];
      for (final value in spec.pivotValues!) {
        context.checkActive();
        if (!AdvancedOperatorSupport.valueMatchesLogicalType(
              value,
              pivotColumn.logicalType,
            ) ||
            (value is NullValue && !pivotColumn.nullable)) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'Declared pivot values must match the pivot column type.',
          );
        }
        final identity = AdvancedValueSemantics.valueIdentity(value);
        if (pivotValues.containsKey(identity)) {
          AdvancedOperatorSupport.fail(
            'D04_ARGUMENT_INVALID',
            'Declared pivot values must be unique.',
          );
        }
        final valueBytes = AdvancedBudgetSupport.estimateValueBytes(value);
        final maxWorkingBytes = AdvancedBudgetSupport.effectiveMaxBytes(
          context,
        );
        if (workingBytes > maxWorkingBytes - valueBytes * 2) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Declared pivot values exceed the working-set budget.',
          );
        }
        workingBytes += valueBytes + identity.length * 3 + 32;
        if (workingBytes > maxWorkingBytes) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Declared pivot values exceed the working-set budget.',
          );
        }
        pivotValues[identity] = value;
      }
    }
    for (final row in input.rows) {
      context.checkActive();
      final value = row[pivotIndex];
      final valueBytes = AdvancedBudgetSupport.estimateValueBytes(value);
      final maxWorkingBytes = AdvancedBudgetSupport.effectiveMaxBytes(context);
      if (workingBytes > maxWorkingBytes - valueBytes * 2) {
        AdvancedOperatorSupport.fail(
          'D04_BUDGET_EXCEEDED',
          'Pivot identity exceeds the configured working-set budget.',
        );
      }
      final identity = AdvancedValueSemantics.valueIdentity(value);
      if (spec.pivotValues != null && !pivotValues.containsKey(identity)) {
        AdvancedOperatorSupport.fail(
          'D04_PIVOT_VALUE_UNDECLARED',
          'Input contains a pivot value that was not declared.',
        );
      }
      if (spec.pivotValues == null && !pivotValues.containsKey(identity)) {
        workingBytes += valueBytes + identity.length * 3 + 32;
        if (workingBytes > AdvancedBudgetSupport.effectiveMaxBytes(context)) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Pivot value index exceeds the configured working-set budget.',
          );
        }
        pivotValues[identity] = value;
      }
      if (pivotValues.length > spec.maxPivotColumns) {
        AdvancedOperatorSupport.fail(
          'D04_PIVOT_COLUMN_LIMIT',
          'Pivot output exceeds the configured column limit.',
        );
      }
    }
    final orderedPivotValues = pivotValues.values.toList();
    if (spec.pivotValues == null) {
      orderedPivotValues.sort(AdvancedValueSemantics.compareValues);
    }
    final projectedColumnCount = keyIndexes.length + orderedPivotValues.length;
    final maxBytes = AdvancedBudgetSupport.effectiveMaxBytes(context);
    if (projectedColumnCount > 0 && projectedColumnCount > maxBytes ~/ 64) {
      AdvancedOperatorSupport.fail(
        'D04_BUDGET_EXCEEDED',
        'Pivot columns exceed the configured metadata budget.',
      );
    }
    final groups = <String, PivotAccumulator>{};
    for (final row in input.rows) {
      context.checkActive();
      final key = <TypedValue>[for (final index in keyIndexes) row[index]];
      final keyBytes = AdvancedBudgetSupport.estimateRowBytes(key) + 96;
      if (workingBytes >
          AdvancedBudgetSupport.effectiveMaxBytes(context) - keyBytes * 2) {
        AdvancedOperatorSupport.fail(
          'D04_BUDGET_EXCEEDED',
          'Pivot key identity exceeds the configured working-set budget.',
        );
      }
      final groupIdentity = jsonEncode(
        key.map(AdvancedValueSemantics.valueIdentity).toList(),
      );
      final pivotValue = row[pivotIndex];
      final cellIdentity = AdvancedValueSemantics.valueIdentity(pivotValue);
      var group = groups[groupIdentity];
      if (group == null) {
        if (workingBytes + keyBytes >
            AdvancedBudgetSupport.effectiveMaxBytes(context)) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Pivot grouping state exceeds the configured working-set budget.',
          );
        }
        if (groups.length >=
            AdvancedBudgetSupport.effectiveMaxRows(context, null)) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Pivot group count exceeds the configured row limit.',
          );
        }
        group = PivotAccumulator(key);
        groups[groupIdentity] = group;
        workingBytes += keyBytes;
      }
      var values = group.cells[cellIdentity];
      if (values == null) {
        if (workingBytes + cellIdentity.length * 3 + 48 >
            AdvancedBudgetSupport.effectiveMaxBytes(context)) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Pivot cells exceed the configured working-set budget.',
          );
        }
        values = <TypedValue>[];
        group.cells[cellIdentity] = values;
        workingBytes += cellIdentity.length * 3 + 48;
      }
      if (values.isNotEmpty && spec.aggregate == null) {
        AdvancedOperatorSupport.fail(
          'D04_PIVOT_DUPLICATE_CELL',
          'Pivot contains a duplicate key and pivot cell.',
        );
      }
      workingBytes +=
          AdvancedBudgetSupport.estimateValueBytes(row[valueIndex]) + 8;
      if (workingBytes > AdvancedBudgetSupport.effectiveMaxBytes(context)) {
        AdvancedOperatorSupport.fail(
          'D04_BUDGET_EXCEEDED',
          'Pivot cell values exceed the configured working-set budget.',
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
    var outputBytes = AdvancedBudgetSupport.estimateColumnBytes(outputColumns);
    for (final group in orderedGroups) {
      context.checkActive();
      var rowBytes = AdvancedBudgetSupport.estimateRowBytes(group.keys);
      for (final pivotValue in orderedPivotValues) {
        final values =
            group.cells[AdvancedValueSemantics.valueIdentity(pivotValue)];
        rowBytes += values == null
            ? 1
            : AdvancedBudgetSupport.estimateRowsBytes(<List<TypedValue>>[
                values,
              ]);
      }
      outputBytes = AdvancedBudgetSupport.checkBeforeAppendBytes(
        currentRows: rows.length,
        currentBytes: outputBytes,
        rowBytes: rowBytes,
        columnCount: outputColumns.length,
        context: context,
      );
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
