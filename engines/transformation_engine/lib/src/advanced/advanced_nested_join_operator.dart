import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_budget_support.dart';
import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';

abstract final class NestedJoinAdvancedOperator {
  static EngineResult<QueryBatch> nestedJoin(
    QueryBatch left,
    QueryBatch right,
    NestedJoinSpec spec,
    OperationContext context,
  ) => AdvancedOperatorSupport.run(left, context, () {
    AdvancedOperatorSupport.validateInput(right, context);
    if (spec.leftKeyIds.isEmpty ||
        spec.leftKeyIds.length != spec.rightKeyIds.length ||
        spec.maxOutputRows <= 0 ||
        spec.maxFanoutPerLeftRow <= 0 ||
        spec.rightNamePrefix.isEmpty) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Join arguments are invalid.',
      );
    }
    final leftKeys = spec.leftKeyIds
        .map((id) => AdvancedOperatorSupport.columnIndex(left, id))
        .toList();
    final rightKeys = spec.rightKeyIds
        .map((id) => AdvancedOperatorSupport.columnIndex(right, id))
        .toList();
    if (leftKeys.toSet().length != leftKeys.length ||
        rightKeys.toSet().length != rightKeys.length) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Join key columns must be unique.',
      );
    }
    for (var index = 0; index < leftKeys.length; index++) {
      final leftType = left.columns[leftKeys[index]].logicalType;
      final rightType = right.columns[rightKeys[index]].logicalType;
      if (!AdvancedOperatorSupport.joinTypesCompatible(leftType, rightType)) {
        AdvancedOperatorSupport.fail(
          'D04_TYPE_MISMATCH',
          'Join key types are incompatible.',
        );
      }
    }
    final rightOutputColumns = AdvancedOperatorSupport.disambiguateRightColumns(
      left.columns,
      right.columns,
      spec.rightNamePrefix,
      nullable: spec.kind != JoinKind.inner,
    );
    final leftOutputColumns = spec.kind == JoinKind.full
        ? left.columns
              .map(
                (column) => QueryColumn(
                  id: column.id,
                  name: column.name,
                  logicalType: column.logicalType,
                  nullable: true,
                ),
              )
              .toList()
        : left.columns;
    final columns = <QueryColumn>[...leftOutputColumns, ...rightOutputColumns];
    final rightRowsBytes = AdvancedBudgetSupport.estimateRowsBytes(right.rows);
    final indexEstimate = rightRowsBytes * 2 + right.rows.length * 96;
    if (indexEstimate > AdvancedBudgetSupport.effectiveMaxBytes(context)) {
      AdvancedOperatorSupport.fail(
        'D04_BUDGET_EXCEEDED',
        'Join index exceeds the configured working-set budget.',
      );
    }
    final rightIndex = <String, List<int>>{};
    for (var rowIndex = 0; rowIndex < right.rows.length; rowIndex++) {
      context.checkActive();
      final row = right.rows[rowIndex];
      final key = AdvancedOperatorSupport.joinKey(
        row,
        rightKeys,
        spec.nullsEqual,
      );
      if (key == null) continue;
      rightIndex.putIfAbsent(key, () => <int>[]).add(rowIndex);
    }
    final matchedRight = <int>{};
    final rows = <List<TypedValue>>[];
    var outputBytes = AdvancedBudgetSupport.estimateColumnBytes(columns);
    final cap = AdvancedBudgetSupport.effectiveMaxRows(
      context,
      spec.maxOutputRows,
    );
    void append(int rowBytes, List<TypedValue> Function() createRow) {
      outputBytes = AdvancedBudgetSupport.checkBeforeAppendBytes(
        currentRows: rows.length,
        currentBytes: outputBytes,
        rowBytes: rowBytes,
        columnCount: columns.length,
        context: context,
        operatorRowLimit: cap,
        rowLimitFailureCode: 'D04_JOIN_ROW_LIMIT',
      );
      final row = createRow();
      rows.add(row);
    }

    for (final leftRow in left.rows) {
      context.checkActive();
      final key = AdvancedOperatorSupport.joinKey(
        leftRow,
        leftKeys,
        spec.nullsEqual,
      );
      final matches = key == null
          ? const <int>[]
          : (rightIndex[key] ?? const <int>[]);
      if (matches.length > spec.maxFanoutPerLeftRow) {
        AdvancedOperatorSupport.fail(
          'D04_JOIN_FANOUT_LIMIT',
          'Join fanout exceeds the configured limit.',
        );
      }
      if (matches.isEmpty) {
        if (spec.kind != JoinKind.inner) {
          append(
            AdvancedBudgetSupport.estimateRowBytes(leftRow) +
                right.columns.length,
            () => <TypedValue>[
              ...leftRow,
              for (final _ in right.columns) const NullValue(),
            ],
          );
        }
        continue;
      }
      for (final rightRowIndex in matches) {
        context.checkActive();
        matchedRight.add(rightRowIndex);
        final rightRow = right.rows[rightRowIndex];
        append(
          AdvancedBudgetSupport.estimateRowBytes(leftRow) +
              AdvancedBudgetSupport.estimateRowBytes(rightRow),
          () => <TypedValue>[...leftRow, ...rightRow],
        );
      }
    }
    if (spec.kind == JoinKind.full) {
      for (
        var rightIndexValue = 0;
        rightIndexValue < right.rows.length;
        rightIndexValue++
      ) {
        context.checkActive();
        if (!matchedRight.contains(rightIndexValue)) {
          final rightRow = right.rows[rightIndexValue];
          append(
            left.columns.length +
                AdvancedBudgetSupport.estimateRowBytes(rightRow),
            () => <TypedValue>[
              for (final _ in left.columns) const NullValue(),
              ...rightRow,
            ],
          );
        }
      }
    }
    return AdvancedOperatorSupport.batch(columns, rows, <String>[
      ...left.warnings,
      ...right.warnings,
    ], partial: left.partial || right.partial);
  });
}
