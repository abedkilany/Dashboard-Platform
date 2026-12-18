import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_budget_support.dart';
import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';

abstract final class UnpivotAdvancedOperator {
  static EngineResult<QueryBatch> unpivot(
    QueryBatch input,
    UnpivotSpec spec,
    OperationContext context,
  ) => AdvancedOperatorSupport.run(input, context, () {
    if (spec.valueColumnIds.isEmpty) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Unpivot requires value columns.',
      );
    }
    final keyIndexes = spec.keyColumnIds
        .map((id) => AdvancedOperatorSupport.columnIndex(input, id))
        .toList();
    final valueIndexes = spec.valueColumnIds
        .map((id) => AdvancedOperatorSupport.columnIndex(input, id))
        .toList();
    if (keyIndexes.toSet().length != keyIndexes.length ||
        valueIndexes.toSet().length != valueIndexes.length ||
        keyIndexes.toSet().intersection(valueIndexes.toSet()).isNotEmpty) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Unpivot key and value columns must be distinct.',
      );
    }
    final outputs = <OutputColumnSpec>[spec.attributeOutput, spec.valueOutput];
    AdvancedOperatorSupport.validateOutputColumns(
      input.columns,
      outputs,
      valueIndexes.toSet(),
    );
    if (spec.attributeOutput.logicalType != 'text') {
      AdvancedOperatorSupport.fail(
        'D04_TYPE_MISMATCH',
        'Unpivot attribute output must have text type.',
      );
    }
    final firstValueType = input.columns[valueIndexes.first].logicalType;
    if (valueIndexes.any(
          (index) => input.columns[index].logicalType != firstValueType,
        ) ||
        spec.valueOutput.logicalType != firstValueType) {
      AdvancedOperatorSupport.fail(
        'D04_TYPE_MISMATCH',
        'Unpivot value columns must share the declared output type.',
      );
    }
    var outputRowCount = 0;
    for (final row in input.rows) {
      context.checkActive();
      outputRowCount += valueIndexes
          .where((index) => spec.includeNulls || row[index] is! NullValue)
          .length;
      if (outputRowCount >
          AdvancedBudgetSupport.effectiveMaxRows(context, null)) {
        AdvancedOperatorSupport.fail(
          'D04_BUDGET_EXCEEDED',
          'Unpivot output exceeds the configured row limit.',
        );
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
    AdvancedOperatorSupport.checkCellBudget(
      outputRowCount,
      columns.length,
      context,
    );
    final rows = <List<TypedValue>>[];
    var outputBytes = AdvancedBudgetSupport.estimateColumnBytes(columns);
    for (final row in input.rows) {
      context.checkActive();
      for (final index in valueIndexes) {
        final value = row[index];
        if (!spec.includeNulls && value is NullValue) continue;
        var rowBytes =
            AdvancedBudgetSupport.estimateValueBytes(value) +
            AdvancedBudgetSupport.estimateValueBytes(
              TextValue(input.columns[index].name),
            );
        for (final keyIndex in keyIndexes) {
          rowBytes += AdvancedBudgetSupport.estimateValueBytes(row[keyIndex]);
        }
        outputBytes = AdvancedBudgetSupport.checkBeforeAppendBytes(
          currentRows: rows.length,
          currentBytes: outputBytes,
          rowBytes: rowBytes,
          columnCount: columns.length,
          context: context,
        );
        rows.add(<TypedValue>[
          for (final keyIndex in keyIndexes) row[keyIndex],
          TextValue(input.columns[index].name),
          value,
        ]);
      }
    }
    return AdvancedOperatorSupport.batch(
      columns,
      rows,
      input.warnings,
      partial: input.partial,
    );
  });
}
