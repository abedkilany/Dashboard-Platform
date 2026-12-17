import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_aggregators.dart';
import 'advanced_budget_support.dart';
import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';
import 'advanced_value_semantics.dart';

abstract final class GroupJoinAdvancedOperators {
  static EngineResult<QueryBatch> group(
    QueryBatch input,
    GroupSpec spec,
    OperationContext context,
  ) => AdvancedOperatorSupport.run(input, context, () {
    if (spec.aggregates.isEmpty ||
        (spec.maxGroups != null && spec.maxGroups! <= 0)) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Group requires aggregates and a positive group cap.',
      );
    }
    final keyIndexes = spec.keyColumnIds
        .map((id) => AdvancedOperatorSupport.columnIndex(input, id))
        .toList();
    if (keyIndexes.toSet().length != keyIndexes.length) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Group key columns must be unique.',
      );
    }
    final outputSpecs = spec.aggregates.map((item) => item.output).toList();
    AdvancedOperatorSupport.validateOutputColumns(
      input.columns,
      outputSpecs,
      <int>{},
    );
    final aggregates = <ResolvedAggregate>[];
    for (final aggregate in spec.aggregates) {
      final operation = aggregate.operation;
      if (!const <String>{
        'countRows',
        'countValues',
        'sum',
        'min',
        'max',
      }.contains(operation)) {
        AdvancedOperatorSupport.fail(
          'D04_OPERATOR_UNSUPPORTED',
          'Group aggregate is unsupported.',
        );
      }
      if (operation == 'countRows') {
        if (aggregate.sourceColumnId != null) {
          AdvancedOperatorSupport.fail(
            'D04_ARGUMENT_INVALID',
            'countRows must not specify a source column.',
          );
        }
        if (aggregate.output.logicalType != 'integer') {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'Count output must be integer.',
          );
        }
        aggregates.add(ResolvedAggregate(aggregate, null));
      } else {
        final sourceId = aggregate.sourceColumnId;
        if (sourceId == null) {
          AdvancedOperatorSupport.fail(
            'D04_ARGUMENT_INVALID',
            'Aggregate source column is required.',
          );
        }
        final sourceIndex = AdvancedOperatorSupport.columnIndex(
          input,
          sourceId,
        );
        if (operation == 'sum' &&
            !const <String>{
              'integer',
              'decimal',
            }.contains(input.columns[sourceIndex].logicalType)) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'sum requires an integer or decimal column.',
          );
        }
        final sourceType = input.columns[sourceIndex].logicalType;
        if (operation == 'sum' && aggregate.output.logicalType != sourceType) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'sum output type must match its numeric source.',
          );
        }
        if ((operation == 'min' || operation == 'max') &&
            aggregate.output.logicalType != sourceType) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'min/max output type must match its source.',
          );
        }
        if (operation == 'sum' &&
            !const <String>{
              'integer',
              'decimal',
            }.contains(aggregate.output.logicalType)) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'sum output must be integer or decimal.',
          );
        }
        if (operation == 'countValues' &&
            aggregate.output.logicalType != 'integer') {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'Count output must be integer.',
          );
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
      final identity = jsonEncode(
        key.map(AdvancedValueSemantics.valueIdentity).toList(),
      );
      var group = groups[identity];
      if (group == null) {
        group = GroupAccumulator(key, aggregates.length);
        groups[identity] = group;
        final maxGroups = AdvancedBudgetSupport.effectiveMaxRows(
          context,
          spec.maxGroups,
        );
        if (groups.length > maxGroups) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Group count exceeds the configured limit.',
          );
        }
      }
      for (var index = 0; index < aggregates.length; index++) {
        group.add(index, aggregates[index], row);
      }
    }

    final ordered = groups.values.toList()
      ..sort(
        (left, right) =>
            AdvancedValueSemantics.compareRows(left.keys, right.keys),
      );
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
          for (var index = 0; index < aggregates.length; index++)
            group.result(index, aggregates[index]),
        ],
    ];
    AdvancedOperatorSupport.checkCellBudget(
      rows.length,
      columns.length,
      context,
    );
    return AdvancedOperatorSupport.batch(
      columns,
      rows,
      input.warnings,
      partial: input.partial,
    );
  });
}
