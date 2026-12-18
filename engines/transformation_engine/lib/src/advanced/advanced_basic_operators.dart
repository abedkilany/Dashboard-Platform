import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_budget_support.dart';
import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';

abstract final class BasicAdvancedOperators {
  static EngineResult<QueryBatch> combineColumns(
    QueryBatch input,
    CombineColumnsSpec spec,
    OperationContext context,
  ) => AdvancedOperatorSupport.run(input, context, () {
    if (spec.sourceColumnIds.isEmpty || spec.delimiter.isEmpty) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Combine requires columns and a delimiter.',
      );
    }
    if (spec.output.logicalType != 'text') {
      AdvancedOperatorSupport.fail(
        'D04_TYPE_MISMATCH',
        'Combine output must have text type.',
      );
    }
    final indexes = spec.sourceColumnIds
        .map((id) => AdvancedOperatorSupport.columnIndex(input, id))
        .toList();
    if (indexes.toSet().length != indexes.length) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Combine source columns must be unique.',
      );
    }
    for (final index in indexes) {
      if (input.columns[index].logicalType != 'text') {
        AdvancedOperatorSupport.fail(
          'D04_TYPE_MISMATCH',
          'Combine sources must be text.',
        );
      }
    }
    AdvancedOperatorSupport.validateOutputColumns(
      input.columns,
      <OutputColumnSpec>[spec.output],
      spec.removeSources ? indexes.toSet() : <int>{},
    );
    final retained = <int>[
      for (var index = 0; index < input.columns.length; index++)
        if (!spec.removeSources || !indexes.contains(index)) index,
    ];
    final columns = <QueryColumn>[
      for (final index in retained) input.columns[index],
      QueryColumn(
        id: spec.output.id,
        name: spec.output.name,
        logicalType: spec.output.logicalType,
        nullable: spec.output.nullable,
      ),
    ];
    AdvancedOperatorSupport.checkCellBudget(
      input.rows.length,
      columns.length,
      context,
    );
    final rows = <List<TypedValue>>[];
    var outputBytes = AdvancedBudgetSupport.estimateColumnBytes(columns);
    for (final row in input.rows) {
      context.checkActive();
      final values = indexes.map((index) => row[index]).toList();
      if (values.any((value) => value is! TextValue && value is! NullValue)) {
        AdvancedOperatorSupport.fail(
          'D04_TYPE_MISMATCH',
          'Combine source contains a non-text value.',
        );
      }
      final hasNull = values.any((value) => value is NullValue);
      var rowBytes = 0;
      for (final index in retained) {
        rowBytes += AdvancedBudgetSupport.estimateValueBytes(row[index]);
      }
      var outputTextLength = 0;
      if (!(hasNull && spec.nullPolicy == CombineNullPolicy.propagate)) {
        var includedValues = 0;
        for (final value in values) {
          if (value is NullValue) {
            if (spec.nullPolicy == CombineNullPolicy.empty) includedValues++;
          } else if (value is TextValue) {
            outputTextLength += value.value.length * 3;
            includedValues++;
          }
        }
        if (includedValues > 1) {
          outputTextLength += (includedValues - 1) * spec.delimiter.length * 3;
        }
        rowBytes += outputTextLength + 8;
      } else {
        rowBytes++;
      }
      outputBytes = AdvancedBudgetSupport.checkBeforeAppendBytes(
        currentRows: rows.length,
        currentBytes: outputBytes,
        rowBytes: rowBytes,
        columnCount: columns.length,
        context: context,
      );
      late TypedValue combined;
      if (hasNull && spec.nullPolicy == CombineNullPolicy.propagate) {
        combined = const NullValue();
      } else {
        final text = <String>[];
        for (final value in values) {
          if (value is NullValue) {
            if (spec.nullPolicy == CombineNullPolicy.empty) text.add('');
          } else if (value is TextValue) {
            text.add(value.value);
          }
        }
        combined = TextValue(text.join(spec.delimiter));
      }
      rows.add(<TypedValue>[
        for (final index in retained) row[index],
        combined,
      ]);
    }
    return AdvancedOperatorSupport.batch(
      columns,
      rows,
      input.warnings,
      partial: input.partial,
    );
  });

  static EngineResult<QueryBatch> replaceValue(
    QueryBatch input,
    ReplaceValueSpec spec,
    OperationContext context,
  ) => AdvancedOperatorSupport.run(input, context, () {
    final index = AdvancedOperatorSupport.columnIndex(input, spec.columnId);
    final logicalType = input.columns[index].logicalType;
    if (!AdvancedOperatorSupport.valueMatchesLogicalType(
          spec.match,
          logicalType,
        ) ||
        !AdvancedOperatorSupport.valueMatchesLogicalType(
          spec.replacement,
          logicalType,
        )) {
      AdvancedOperatorSupport.fail(
        'D04_TYPE_MISMATCH',
        'Replacement values must match the column type.',
      );
    }
    if (spec.replacement is NullValue && !input.columns[index].nullable) {
      AdvancedOperatorSupport.fail(
        'D04_TYPE_MISMATCH',
        'Cannot replace with null in a non-nullable column.',
      );
    }
    final rows = <List<TypedValue>>[];
    var outputBytes = AdvancedBudgetSupport.estimateColumnBytes(input.columns);
    for (final row in input.rows) {
      context.checkActive();
      final replaced = AdvancedOperatorSupport.sameValue(
        row[index],
        spec.match,
        spec.textComparison,
      );
      outputBytes = AdvancedBudgetSupport.checkBeforeAppendBytes(
        currentRows: rows.length,
        currentBytes: outputBytes,
        rowBytes:
            AdvancedBudgetSupport.estimateRowBytes(row) -
            AdvancedBudgetSupport.estimateValueBytes(row[index]) +
            AdvancedBudgetSupport.estimateValueBytes(
              replaced ? spec.replacement : row[index],
            ),
        columnCount: input.columns.length,
        context: context,
      );
      final next = List<TypedValue>.of(row);
      if (replaced) {
        next[index] = spec.replacement;
      }
      rows.add(next);
    }
    return AdvancedOperatorSupport.batch(
      input.columns,
      rows,
      input.warnings,
      partial: input.partial,
    );
  });
}
