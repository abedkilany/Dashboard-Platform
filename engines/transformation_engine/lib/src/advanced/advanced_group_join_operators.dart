import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';
import 'advanced_budget_support.dart';
import 'advanced_aggregators.dart';
import 'advanced_value_semantics.dart';

abstract final class GroupJoinAdvancedOperators {
  static EngineResult<QueryBatch> group(
    QueryBatch input,
    GroupSpec spec,
    OperationContext context,
  ) =>
      AdvancedOperatorSupport.run(input, context, () {
        if (spec.aggregates.isEmpty || (spec.maxGroups != null && spec.maxGroups! <= 0)) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Group requires aggregates and a positive group cap.');
        }
        final keyIndexes = spec.keyColumnIds.map((id) => AdvancedOperatorSupport.columnIndex(input, id)).toList();
        if (keyIndexes.toSet().length != keyIndexes.length) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Group key columns must be unique.');
        }
        final outputSpecs = spec.aggregates.map((item) => item.output).toList();
        AdvancedOperatorSupport.validateOutputColumns(input.columns, outputSpecs, <int>{});
        final aggregates = <ResolvedAggregate>[];
        for (final aggregate in spec.aggregates) {
          final operation = aggregate.operation;
          if (!const <String>{'countRows', 'countValues', 'sum', 'min', 'max'}.contains(operation)) {
            AdvancedOperatorSupport.fail('D04_OPERATOR_UNSUPPORTED', 'Group aggregate is unsupported.');
          }
          if (operation == 'countRows') {
            if (aggregate.sourceColumnId != null) {
              AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'countRows must not specify a source column.');
            }
            if (aggregate.output.logicalType != 'integer') {
              AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Count output must be integer.');
            }
            aggregates.add(ResolvedAggregate(aggregate, null));
          } else {
            final sourceId = aggregate.sourceColumnId;
            if (sourceId == null) {
              AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Aggregate source column is required.');
            }
            final sourceIndex = AdvancedOperatorSupport.columnIndex(input, sourceId);
            if (operation == 'sum' &&
                !const <String>{'integer', 'decimal'}.contains(input.columns[sourceIndex].logicalType)) {
              AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'sum requires an integer or decimal column.');
            }
          final sourceType = input.columns[sourceIndex].logicalType;
          if (operation == 'sum' && aggregate.output.logicalType != sourceType) {
            AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'sum output type must match its numeric source.');
          }
          if ((operation == 'min' || operation == 'max') &&
              aggregate.output.logicalType != sourceType) {
            AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'min/max output type must match its source.');
          }
          if (operation == 'sum' &&
              !const <String>{'integer', 'decimal'}.contains(aggregate.output.logicalType)) {
            AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'sum output must be integer or decimal.');
          }
          if (operation == 'countValues' && aggregate.output.logicalType != 'integer') {
            AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Count output must be integer.');
          }
            aggregates.add(ResolvedAggregate(aggregate, sourceIndex));
          }
        }

        final groups = <String, GroupAccumulator>{};
        if (keyIndexes.isEmpty && input.rows.isEmpty) {
          groups['[]'] = GroupAccumulator(const <TypedValue>[], aggregates.length);
        }
        for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
          context.checkActive();
          final row = input.rows[rowIndex];
          final key = <TypedValue>[for (final index in keyIndexes) row[index]];
          final identity = jsonEncode(key.map(AdvancedValueSemantics.valueIdentity).toList());
          var group = groups[identity];
          if (group == null) {
            group = GroupAccumulator(key, aggregates.length);
            groups[identity] = group;
            final maxGroups = AdvancedBudgetSupport.effectiveMaxRows(context, spec.maxGroups);
            if (groups.length > maxGroups) {
              AdvancedOperatorSupport.fail('D04_BUDGET_EXCEEDED', 'Group count exceeds the configured limit.');
            }
          }
          for (var index = 0; index < aggregates.length; index++) {
            group.add(index, aggregates[index], row);
          }
        }

        final ordered = groups.values.toList()
          ..sort((left, right) => AdvancedValueSemantics.compareRows(left.keys, right.keys));
        final columns = <QueryColumn>[
          for (final index in keyIndexes) input.columns[index],
          for (final aggregate in spec.aggregates)
            QueryColumn(
              id: aggregate.output.id,
              name: aggregate.output.name,
              logicalType: AdvancedValueSemantics.aggregateType(aggregate),
              nullable: aggregate.output.nullable,
            ),
        ];
        final rows = <List<TypedValue>>[
          for (final group in ordered)
            <TypedValue>[
              ...group.keys,
              for (var index = 0; index < aggregates.length; index++) group.result(index, aggregates[index]),
            ],
        ];
        AdvancedOperatorSupport.checkCellBudget(rows.length, columns.length, context);
        return AdvancedOperatorSupport.batch(columns, rows, input.warnings, partial: input.partial);
      });

  static EngineResult<QueryBatch> nestedJoin(
    QueryBatch left,
    QueryBatch right,
    NestedJoinSpec spec,
    OperationContext context,
  ) =>
      AdvancedOperatorSupport.run(left, context, () {
        AdvancedOperatorSupport.validateInput(right, context);
        if (spec.leftKeyIds.isEmpty ||
            spec.leftKeyIds.length != spec.rightKeyIds.length ||
            spec.maxOutputRows <= 0 ||
            spec.maxFanoutPerLeftRow <= 0 ||
            spec.rightNamePrefix.isEmpty) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Join arguments are invalid.');
        }
        final leftKeys = spec.leftKeyIds.map((id) => AdvancedOperatorSupport.columnIndex(left, id)).toList();
        final rightKeys = spec.rightKeyIds.map((id) => AdvancedOperatorSupport.columnIndex(right, id)).toList();
        if (leftKeys.toSet().length != leftKeys.length || rightKeys.toSet().length != rightKeys.length) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Join key columns must be unique.');
        }
        for (var index = 0; index < leftKeys.length; index++) {
          final leftType = left.columns[leftKeys[index]].logicalType;
          final rightType = right.columns[rightKeys[index]].logicalType;
          if (!AdvancedOperatorSupport.joinTypesCompatible(leftType, rightType)) {
            AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Join key types are incompatible.');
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
                .map((column) => QueryColumn(
                      id: column.id,
                      name: column.name,
                      logicalType: column.logicalType,
                      nullable: true,
                    ))
                .toList()
            : left.columns;
        final columns = <QueryColumn>[...leftOutputColumns, ...rightOutputColumns];
        final rightIndex = <String, List<int>>{};
        for (var rowIndex = 0; rowIndex < right.rows.length; rowIndex++) {
          context.checkActive();
          final row = right.rows[rowIndex];
          final key = AdvancedOperatorSupport.joinKey(row, rightKeys, spec.nullsEqual);
          if (key == null) continue;
          rightIndex.putIfAbsent(key, () => <int>[]).add(rowIndex);
        }
        final matchedRight = <int>{};
        final rows = <List<TypedValue>>[];
        final cap = AdvancedBudgetSupport.effectiveMaxRows(context, spec.maxOutputRows);
        void append(List<TypedValue> row) {
          if (rows.length >= cap) {
            AdvancedOperatorSupport.fail('D04_JOIN_ROW_LIMIT', 'Join output exceeds the configured row limit.');
          }
          AdvancedOperatorSupport.checkCellBudget(rows.length + 1, columns.length, context);
          rows.add(row);
        }

        for (final leftRow in left.rows) {
          context.checkActive();
          final key = AdvancedOperatorSupport.joinKey(leftRow, leftKeys, spec.nullsEqual);
          final matches = key == null ? const <int>[] : (rightIndex[key] ?? const <int>[]);
          if (matches.length > spec.maxFanoutPerLeftRow) {
            AdvancedOperatorSupport.fail('D04_JOIN_FANOUT_LIMIT', 'Join fanout exceeds the configured limit.');
          }
          if (matches.isEmpty) {
            if (spec.kind != JoinKind.inner) {
              append(<TypedValue>[...leftRow, for (final _ in right.columns) const NullValue()]);
            }
            continue;
          }
          for (final rightRowIndex in matches) {
            context.checkActive();
            matchedRight.add(rightRowIndex);
            append(<TypedValue>[...leftRow, ...right.rows[rightRowIndex]]);
          }
        }
        if (spec.kind == JoinKind.full) {
          for (var rightIndexValue = 0; rightIndexValue < right.rows.length; rightIndexValue++) {
            context.checkActive();
            if (!matchedRight.contains(rightIndexValue)) {
              append(<TypedValue>[
                for (final _ in left.columns) const NullValue(),
                ...right.rows[rightIndexValue],
              ]);
            }
          }
        }
        return AdvancedOperatorSupport.batch(
          columns,
          rows,
          <String>[...left.warnings, ...right.warnings],
          partial: left.partial || right.partial,
        );
      });




}
}
