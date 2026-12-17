import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';

abstract final class BasicAdvancedOperators {
  static EngineResult<QueryBatch> splitColumn(
    QueryBatch input,
    SplitColumnSpec spec,
    OperationContext context,
  ) =>
      AdvancedOperatorSupport.run(input, context, () {
        if (spec.delimiter.isEmpty || spec.outputs.isEmpty) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Split requires a delimiter and outputs.');
        }
        if (spec.outputs.any((output) => output.logicalType != 'text')) {
          AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Split outputs must have text type.');
        }
        if (spec.remainderOutputIndex != null &&
            (spec.remainderOutputIndex! < 0 ||
                spec.remainderOutputIndex! >= spec.outputs.length)) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Remainder output index is invalid.');
        }
        final sourceIndex = AdvancedOperatorSupport.columnIndex(input, spec.sourceColumnId);
        final source = input.columns[sourceIndex];
        if (source.logicalType != 'text') {
          AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Split source must be text.');
        }
        AdvancedOperatorSupport.validateOutputColumns(input.columns, spec.outputs, <int>{
          if (spec.removeSource) sourceIndex,
        });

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
        AdvancedOperatorSupport.checkCellBudget(input.rows.length, columns.length, context);
        final rows = <List<TypedValue>>[];
        for (final row in input.rows) {
          context.checkActive();
          final value = row[sourceIndex];
          List<String>? parts;
          if (value is TextValue) parts = value.value.split(spec.delimiter);
          if (value is! TextValue && value is! NullValue) {
            AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Split source contains a non-text value.');
          }
          if (parts != null && parts.length > spec.outputs.length) {
            if (spec.remainderOutputIndex == null) {
              AdvancedOperatorSupport.fail('D04_SPLIT_EXTRA_PART', 'Split produced more parts than outputs.');
            }
            final remainderIndex = spec.remainderOutputIndex!;
            final prefix = parts.take(remainderIndex).toList();
            final remainder = parts.skip(remainderIndex).join(spec.delimiter);
            parts = <String>[...prefix, remainder];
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
                  AdvancedOperatorSupport.fail('D04_SPLIT_PART_MISSING', 'A split part is missing.');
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
        return AdvancedOperatorSupport.batch(columns, rows, input.warnings, partial: input.partial);
      });

  static EngineResult<QueryBatch> combineColumns(
    QueryBatch input,
    CombineColumnsSpec spec,
    OperationContext context,
  ) =>
      AdvancedOperatorSupport.run(input, context, () {
        if (spec.sourceColumnIds.isEmpty || spec.delimiter.isEmpty) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Combine requires columns and a delimiter.');
        }
        if (spec.output.logicalType != 'text') {
          AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Combine output must have text type.');
        }
        final indexes = spec.sourceColumnIds.map((id) => AdvancedOperatorSupport.columnIndex(input, id)).toList();
        if (indexes.toSet().length != indexes.length) {
          AdvancedOperatorSupport.fail('D04_ARGUMENT_INVALID', 'Combine source columns must be unique.');
        }
        for (final index in indexes) {
          if (input.columns[index].logicalType != 'text') {
            AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Combine sources must be text.');
          }
        }
        AdvancedOperatorSupport.validateOutputColumns(input.columns, <OutputColumnSpec>[spec.output],
            spec.removeSources ? indexes.toSet() : <int>{});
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
        AdvancedOperatorSupport.checkCellBudget(input.rows.length, columns.length, context);
        final rows = <List<TypedValue>>[];
        for (final row in input.rows) {
          context.checkActive();
          final values = indexes.map((index) => row[index]).toList();
          if (values.any((value) => value is! TextValue && value is! NullValue)) {
            AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Combine source contains a non-text value.');
          }
          final hasNull = values.any((value) => value is NullValue);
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
          rows.add(<TypedValue>[for (final index in retained) row[index], combined]);
        }
        return AdvancedOperatorSupport.batch(columns, rows, input.warnings, partial: input.partial);
      });

  static EngineResult<QueryBatch> replaceValue(
    QueryBatch input,
    ReplaceValueSpec spec,
    OperationContext context,
  ) =>
      AdvancedOperatorSupport.run(input, context, () {
        final index = AdvancedOperatorSupport.columnIndex(input, spec.columnId);
        final logicalType = input.columns[index].logicalType;
        if (!AdvancedOperatorSupport.valueMatchesLogicalType(spec.match, logicalType) ||
            !AdvancedOperatorSupport.valueMatchesLogicalType(spec.replacement, logicalType)) {
          AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Replacement values must match the column type.');
        }
        if (spec.replacement is NullValue && !input.columns[index].nullable) {
          AdvancedOperatorSupport.fail('D04_TYPE_MISMATCH', 'Cannot replace with null in a non-nullable column.');
        }
        final rows = <List<TypedValue>>[];
        for (final row in input.rows) {
          context.checkActive();
          final next = List<TypedValue>.of(row);
          if (AdvancedOperatorSupport.sameValue(row[index], spec.match, spec.textComparison)) {
            next[index] = spec.replacement;
          }
          rows.add(next);
        }
        return AdvancedOperatorSupport.batch(input.columns, rows, input.warnings, partial: input.partial);
      });


}
