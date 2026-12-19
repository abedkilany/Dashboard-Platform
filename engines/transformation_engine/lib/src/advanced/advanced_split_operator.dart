import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_budget_support.dart';
import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';

abstract final class SplitAdvancedOperator {
  static EngineResult<QueryBatch> splitColumn(
    QueryBatch input,
    SplitColumnSpec spec,
    OperationContext context,
  ) => AdvancedOperatorSupport.run(input, context, () {
    if (spec.delimiter.isEmpty || spec.outputs.isEmpty) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Split requires a delimiter and outputs.',
      );
    }
    if (spec.outputs.any((output) => output.logicalType != 'text')) {
      AdvancedOperatorSupport.fail(
        'D04_TYPE_MISMATCH',
        'Split outputs must have text type.',
      );
    }
    if (spec.remainderOutputIndex != null &&
        (spec.remainderOutputIndex! < 0 ||
            spec.remainderOutputIndex! >= spec.outputs.length)) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Remainder output index is invalid.',
      );
    }
    final sourceIndex = AdvancedOperatorSupport.columnIndex(
      input,
      spec.sourceColumnId,
    );
    final source = input.columns[sourceIndex];
    if (source.logicalType != 'text') {
      AdvancedOperatorSupport.fail(
        'D04_TYPE_MISMATCH',
        'Split source must be text.',
      );
    }
    AdvancedOperatorSupport.validateOutputColumns(
      input.columns,
      spec.outputs,
      <int>{if (spec.removeSource) sourceIndex},
    );

    final retained = <int>[
      for (var index = 0; index < input.columns.length; index++)
        if (!spec.removeSource || index != sourceIndex) index,
    ];
    final columns = <QueryColumn>[
      for (final index in retained) input.columns[index],
      for (final output in spec.outputs)
        QueryColumn(
          id: output.id,
          name: output.name,
          logicalType: output.logicalType,
          nullable: output.nullable,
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
      final value = row[sourceIndex];
      var rowBytes = 0;
      for (final index in retained) {
        rowBytes += AdvancedBudgetSupport.estimateValueBytes(row[index]);
      }
      rowBytes += value is TextValue
          ? AdvancedBudgetSupport.estimateValueBytes(value)
          : spec.outputs.length;
      rowBytes += spec.outputs.length * 8;
      outputBytes = AdvancedBudgetSupport.checkBeforeAppendBytes(
        currentRows: rows.length,
        currentBytes: outputBytes,
        rowBytes: rowBytes,
        columnCount: columns.length,
        context: context,
      );
      List<String>? parts;
      if (value is TextValue) {
        parts = _boundedSplitParts(value.value, spec);
      }
      if (value is! TextValue && value is! NullValue) {
        AdvancedOperatorSupport.fail(
          'D04_TYPE_MISMATCH',
          'Split source contains a non-text value.',
        );
      }
      final outputValues = <TypedValue>[];
      for (var index = 0; index < spec.outputs.length; index++) {
        if (parts == null) {
          outputValues.add(const NullValue());
          continue;
        }
        if (index >= parts.length) {
          switch (spec.missingPart) {
            case MissingSplitPart.nullValue:
              outputValues.add(const NullValue());
              break;
            case MissingSplitPart.emptyText:
              outputValues.add(const TextValue(''));
              break;
            case MissingSplitPart.error:
              AdvancedOperatorSupport.fail(
                'D04_SPLIT_PART_MISSING',
                'A split part is missing.',
              );
          }
          continue;
        }
        var part = parts[index];
        if (spec.trimWhitespace) part = part.trim();
        outputValues.add(TextValue(part));
      }
      rows.add(<TypedValue>[
        for (final index in retained) row[index],
        ...outputValues,
      ]);
    }
    return AdvancedOperatorSupport.batch(
      columns,
      rows,
      input.warnings,
      partial: input.partial,
    );
  });

  /// Splits only far enough to fill the declared outputs and determine
  /// whether overflow exists. When a remainder output is configured, it
  /// reconstructs that suffix directly from the source text instead of
  /// allocating an unbounded list of every split part.
  static List<String> _boundedSplitParts(
    String text,
    SplitColumnSpec spec,
  ) {
    final parts = <String>[];
    var cursor = 0;
    for (var index = 0; index <= spec.outputs.length; index++) {
      final delimiterIndex = text.indexOf(spec.delimiter, cursor);
      if (delimiterIndex < 0) {
        parts.add(text.substring(cursor));
        break;
      }
      parts.add(text.substring(cursor, delimiterIndex));
      cursor = delimiterIndex + spec.delimiter.length;
      if (index == spec.outputs.length) break;
    }

    if (parts.length <= spec.outputs.length) return parts;
    final remainderIndex = spec.remainderOutputIndex;
    if (remainderIndex == null) {
      AdvancedOperatorSupport.fail(
        'D04_SPLIT_EXTRA_PART',
        'Split produced more parts than outputs.',
      );
    }

    cursor = 0;
    for (var index = 0; index < remainderIndex; index++) {
      final delimiterIndex = text.indexOf(spec.delimiter, cursor);
      if (delimiterIndex < 0) return parts;
      cursor = delimiterIndex + spec.delimiter.length;
    }
    return <String>[
      ...parts.take(remainderIndex),
      text.substring(cursor),
    ];
  }
}
