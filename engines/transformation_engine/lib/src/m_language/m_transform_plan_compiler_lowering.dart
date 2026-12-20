part of 'm_transform_plan_compiler.dart';

final class _MCompileCall with _MTransformPlanValues, _MTransformPlanLowering {
  _MCompileCall(_MCompileColumns? columns)
    : columnIdsByName = {
        for (final column in columns?.values ?? const <_MCompileColumn>[])
          column.name: column.id,
      },
      logicalTypesByName = {
        for (final column in columns?.values ?? const <_MCompileColumn>[])
          if (column.type case final type?) column.name: type,
      };

  @override
  final Map<String, ColumnId> columnIdsByName;
  @override
  final Map<String, String> logicalTypesByName;
}

mixin _MTransformPlanLowering on _MTransformPlanValues {
  Object _compileCall(
    String stepId,
    MTableCall call,
    Map<String, TransformInputRef> refs,
    Set<String> reservedBindingNames,
  ) {
    if (call.function == 'Combine') {
      if (call.args.length != 1 || call.args.single is! MList) {
        return MTransformPlanCompiler._failure(
          'm.compileCombineInputsRequired',
          call.span,
        );
      }
      final inputs = <TransformInputRef>[];
      for (final expression in (call.args.single as MList).values) {
        if (expression is! MIdentifier || refs[expression.name] == null) {
          return MTransformPlanCompiler._failure(
            'm.compileUnknownInput',
            expression.span,
          );
        }
        inputs.add(refs[expression.name]!);
      }
      if (inputs.length < 2) {
        return MTransformPlanCompiler._failure(
          'm.compileCombineInputsRequired',
          call.span,
        );
      }
      return _multiInputStep(stepId, 'append', const {}, inputs);
    }
    if (call.args.isEmpty || call.args.first is! MIdentifier) {
      return MTransformPlanCompiler._failure(
        'm.compileInputRequired',
        call.span,
      );
    }
    final inputName = (call.args.first as MIdentifier).name;
    final inputRef = refs[inputName];
    if (inputRef == null)
      return MTransformPlanCompiler._failure(
        'm.compileUnknownInput',
        call.span,
      );
    final options = call.args.skip(1).toList();
    switch (call.function) {
      case 'SelectColumns':
        if (options.length != 1)
          return MTransformPlanCompiler._failure('m.compileArity', call.span);
        final ids = _columnIds(_stringList(options.single));
        return _step(stepId, 'selectColumns', {
          'columnIds': _textList(ids),
        }, inputRef);
      case 'RenameColumns':
        if (options.length != 1)
          return MTransformPlanCompiler._failure('m.compileArity', call.span);
        final pairs = _pairs(options.single);
        final renames = <String, TransformArgument>{};
        for (final pair in pairs) {
          final columnId = _columnId(pair.$1);
          if (renames.containsKey(columnId)) {
            return MTransformPlanCompiler._failure(
              'm.compileDuplicateColumn',
              call.span,
            );
          }
          renames[columnId] = _text(pair.$2);
        }
        return _step(stepId, 'renameColumns', {
          'renames': RecordTransformArgument(renames),
        }, inputRef);
      case 'SelectRows':
        if (options.length != 1 || options.single is! MEach) {
          return MTransformPlanCompiler._failure(
            'm.compilePredicateRequired',
            call.span,
          );
        }
        final predicate = _predicate((options.single as MEach).body);
        return _step(stepId, 'filterRows', {'predicate': predicate}, inputRef);
      case 'Distinct':
        if (options.length > 1) {
          return MTransformPlanCompiler._failure('m.compileArity', call.span);
        }
        final ids = options.isEmpty
            ? columnIdsByName.values.toList()
            : _columnIds(_stringList(options.single));
        if (ids.isEmpty || ids.toSet().length != ids.length) {
          return MTransformPlanCompiler._failure(
            'm.compileDistinctColumnsRequired',
            call.span,
          );
        }
        return _step(stepId, 'distinctRows', {
          'keyColumnIds': _textList(ids),
        }, inputRef);
      case 'SelectRowsWithErrors':
        if (options.length > 1)
          return MTransformPlanCompiler._failure('m.compileArity', call.span);
        final args = <String, TransformArgument>{};
        if (options.isNotEmpty) {
          args['columnIds'] = _textList(
            _columnIds(_stringList(options.single)),
          );
        }
        return _step(stepId, 'selectRowsWithErrors', args, inputRef);
      case 'Profile':
        if (options.length > 2 ||
            (options.isNotEmpty &&
                options.first is! MLiteral &&
                !(options.first is MList &&
                    (options.first as MList).values.isEmpty)) ||
            (options.isNotEmpty &&
                options.first is MLiteral &&
                (options.first as MLiteral).kind != MLiteralKind.nullValue)) {
          return MTransformPlanCompiler._failure(
            'm.compileProfileAdditionalAggregatesUnsupported',
            call.span,
          );
        }
        final selected = options.length == 2 ? options.last : null;
        final allColumns =
            selected == null ||
            (selected is MLiteral && selected.kind == MLiteralKind.nullValue);
        final fields = <String, TransformArgument>{
          if (!allColumns)
            'columnIds': _textList(_columnIds(_stringList(selected))),
        };
        return _step(stepId, 'profile', fields, inputRef);
      case 'Sort':
        if (options.length != 1)
          return MTransformPlanCompiler._failure('m.compileArity', call.span);
        final keys = <TransformArgument>[];
        for (final pair in _pairs(options.single)) {
          final order = pair.$2;
          final ascending = switch (order) {
            'Order.Ascending' => true,
            'Order.Descending' => false,
            _ => throw const TransformProtocolException('m.compileSortOrder'),
          };
          keys.add(
            RecordTransformArgument({
              'columnId': _text(_columnId(pair.$1)),
              'ascending': ScalarTransformArgument(BooleanValue(ascending)),
              // M's null value compares below ordinary values; reverse its
              // placement with the requested sort direction.
              'nullsFirst': ScalarTransformArgument(BooleanValue(ascending)),
            }),
          );
        }
        return _step(stepId, 'sortRows', {
          'keys': ListTransformArgument(keys),
        }, inputRef);
      case 'TransformColumnTypes':
        if (options.length != 1)
          return MTransformPlanCompiler._failure('m.compileArity', call.span);
        final conversions = <TransformArgument>[];
        final seen = <String>{};
        for (final item in _rawPairs(options.single)) {
          final columnId = _columnId(item.$1);
          if (!seen.add(columnId)) {
            return MTransformPlanCompiler._failure(
              'm.compileDuplicateColumn',
              call.span,
            );
          }
          final targetType = _mType(item.$2);
          conversions.add(
            RecordTransformArgument({
              'columnId': _text(columnId),
              'targetType': _text(targetType),
            }),
          );
        }
        return _step(stepId, 'convertTypes', {
          'conversions': ListTransformArgument(conversions),
        }, inputRef);
      case 'SplitColumn':
        if (options.length != 3 ||
            options[0] is! MLiteral ||
            (options[0] as MLiteral).kind != MLiteralKind.text ||
            options[1] is! MFunctionCall ||
            (options[1] as MFunctionCall).function !=
                'Splitter.SplitTextByDelimiter') {
          return MTransformPlanCompiler._failure(
            'm.compileSplitShapeUnsupported',
            call.span,
          );
        }
        final sourceName = (options[0] as MLiteral).value as String;
        final splitter = options[1] as MFunctionCall;
        final delimiter = _textDelimiter(
          splitter,
          'Splitter.SplitTextByDelimiter',
        );
        final outputNames = _stringList(options[2]);
        if (outputNames.toSet().length != outputNames.length) {
          return MTransformPlanCompiler._failure(
            'm.compileDuplicateOutputColumn',
            call.span,
          );
        }
        final outputColumns = outputNames
            .map((name) => _outputColumn(stepId, name, 'text'))
            .toList();
        return _step(stepId, 'splitColumn', {
          'sourceColumnId': _text(_columnId(sourceName)),
          'delimiter': _text(delimiter),
          'outputs': ListTransformArgument(outputColumns),
          'missingPart': _text('nullValue'),
          'trimWhitespace': _boolean(false),
          'removeSource': _boolean(true),
          'remainderOutputIndex': _null(),
        }, inputRef);
      case 'CombineColumns':
        if (options.length != 3 ||
            options[0] is! MList ||
            options[1] is! MFunctionCall ||
            (options[1] as MFunctionCall).function !=
                'Combiner.CombineTextByDelimiter' ||
            options[2] is! MLiteral ||
            (options[2] as MLiteral).kind != MLiteralKind.text) {
          return MTransformPlanCompiler._failure(
            'm.compileCombineColumnsShapeUnsupported',
            call.span,
          );
        }
        final sourceIds = _columnIds(_stringList(options[0]));
        final combiner = options[1] as MFunctionCall;
        final delimiter = _textDelimiter(
          combiner,
          'Combiner.CombineTextByDelimiter',
        );
        final outputName = (options[2] as MLiteral).value as String;
        return _step(stepId, 'combineColumns', {
          'sourceColumnIds': _textList(sourceIds),
          'output': _outputColumn(stepId, outputName, 'text'),
          'delimiter': _text(delimiter),
          'nullPolicy': _text('skip'),
          'removeSources': _boolean(true),
        }, inputRef);
      case 'Group':
        if (options.length != 2 || options[1] is! MList) {
          return MTransformPlanCompiler._failure(
            'm.compileGroupShapeUnsupported',
            call.span,
          );
        }
        final keyIds = _columnIds(_stringList(options[0]));
        final aggregateExpressions = (options[1] as MList).values;
        if (aggregateExpressions.isEmpty) {
          return MTransformPlanCompiler._failure(
            'm.compileGroupAggregatesRequired',
            call.span,
          );
        }
        final aggregates = <TransformArgument>[];
        for (final expression in aggregateExpressions) {
          if (expression is! MList ||
              expression.values.length != 3 ||
              expression.values[0] is! MLiteral ||
              (expression.values[0] as MLiteral).kind != MLiteralKind.text ||
              expression.values[1] is! MEach ||
              expression.values[2] is! MIdentifier) {
            return MTransformPlanCompiler._failure(
              'm.compileGroupAggregateShapeUnsupported',
              call.span,
            );
          }
          final each = expression.values[1] as MEach;
          if (each.body is! MFunctionCall) {
            return MTransformPlanCompiler._failure(
              'm.compileGroupAggregateUnsupported',
              call.span,
            );
          }
          final functionCall = each.body as MFunctionCall;
          final operation = _aggregateName(
            MIdentifier(span: functionCall.span, name: functionCall.function),
          );
          final outputName = (expression.values[0] as MLiteral).value as String;
          final outputType = _mType(expression.values[2]);
          if (operation == null) {
            return MTransformPlanCompiler._failure(
              'm.compileGroupAggregateUnsupported',
              call.span,
            );
          }
          final aggregate = <String, TransformArgument>{
            'output': _outputColumn(stepId, outputName, outputType),
            'operation': _text(operation),
          };
          if (functionCall.args.length != 1) {
            return MTransformPlanCompiler._failure(
              'm.compileGroupSourceUnsupported',
              call.span,
            );
          }
          if (operation == 'countRows' || operation == 'countListItems') {
            if (outputType != 'integer') {
              return MTransformPlanCompiler._failure(
                'm.compileGroupCountTypeInvalid',
                call.span,
              );
            }
            if (operation == 'countRows') {
              if (functionCall.args.single is! MIdentifier ||
                  (functionCall.args.single as MIdentifier).name != '_') {
                return MTransformPlanCompiler._failure(
                  'm.compileGroupSourceUnsupported',
                  call.span,
                );
              }
            } else {
              if (functionCall.args.single is! MFieldReference) {
                return MTransformPlanCompiler._failure(
                  'm.compileGroupSourceUnsupported',
                  call.span,
                );
              }
              final sourceName =
                  (functionCall.args.single as MFieldReference).name;
              aggregate['sourceColumnId'] = _text(_columnId(sourceName));
            }
          } else {
            if (functionCall.args.single is! MFieldReference) {
              return MTransformPlanCompiler._failure(
                'm.compileGroupSourceUnsupported',
                call.span,
              );
            }
            final sourceName =
                (functionCall.args.single as MFieldReference).name;
            final sourceType = logicalTypesByName[sourceName];
            if (sourceType == null ||
                (operation == 'sum' &&
                    !{'integer', 'decimal'}.contains(sourceType)) ||
                ((operation == 'sum' ||
                        operation == 'min' ||
                        operation == 'max') &&
                    outputType != sourceType)) {
              return MTransformPlanCompiler._failure(
                'm.compileGroupTypeMismatch',
                call.span,
              );
            }
            aggregate['sourceColumnId'] = _text(_columnId(sourceName));
          }
          aggregates.add(RecordTransformArgument(aggregate));
        }
        return _step(stepId, 'group', {
          'keyColumnIds': _textList(keyIds),
          'aggregates': ListTransformArgument(aggregates),
          'maxGroups': _integer(1000),
        }, inputRef);
      case 'ReplaceValue':
        if (options.length != 4 ||
            options[0] is! MLiteral ||
            options[1] is! MLiteral ||
            options[2] is! MIdentifier ||
            options[3] is! MList) {
          return MTransformPlanCompiler._failure(
            'm.compileReplaceValueShapeUnsupported',
            call.span,
          );
        }
        if ((options[2] as MIdentifier).name != 'Replacer.ReplaceValue') {
          return MTransformPlanCompiler._failure(
            'm.compileReplaceValueUnsupported',
            call.span,
          );
        }
        final columns = _columnIds(_stringList(options[3]));
        if (columns.length > 64) {
          return MTransformPlanCompiler._failure(
            'm.compileReplaceValueColumnLimit',
            call.span,
          );
        }
        final match = _scalar(options[0] as MLiteral);
        final replacement = _scalar(options[1] as MLiteral);
        final steps = <TransformStep>[];
        var currentRef = inputRef;
        for (var index = 0; index < columns.length; index++) {
          final id = index == columns.length - 1
              ? stepId
              : _derivedStepId(
                  stepId,
                  'replace_$index',
                  refs,
                  reservedBindingNames,
                );
          steps.add(
            _step(id, 'replaceValue', {
              'columnId': _text(columns[index]),
              'match': match,
              'replacement': replacement,
              'textComparison': _text('ordinal'),
            }, currentRef),
          );
          currentRef = TransformInputRef(kind: TransformInputKind.step, id: id);
        }
        return steps;
      case 'Pivot':
        if (options.length < 3 ||
            options.length > 4 ||
            options[0] is! MList ||
            options[1] is! MLiteral ||
            options[2] is! MLiteral) {
          return MTransformPlanCompiler._failure(
            'm.compilePivotShapeUnsupported',
            call.span,
          );
        }
        final pivotColumnId = _columnId(
          (options[1] as MLiteral).value as String,
        );
        final valueColumnId = _columnId(
          (options[2] as MLiteral).value as String,
        );
        final pivotKeys = _allColumnIdsExcept({pivotColumnId, valueColumnId})
            .toList();
        if (pivotKeys.isEmpty) {
          return MTransformPlanCompiler._failure(
            'm.compilePivotKeysRequired',
            call.span,
          );
        }
        final args = <String, TransformArgument>{
          'keyColumnIds': _textList(pivotKeys),
          'pivotColumnId': _text(pivotColumnId),
          'valueColumnId': _text(valueColumnId),
          'maxPivotColumns': _integer(256),
          'pivotValues': ListTransformArgument(
            _scalarList(options[0] as MList),
          ),
        };
        if (options.length == 4) {
          final aggregate = _aggregateName(options[3]);
          if (aggregate == null) {
            return MTransformPlanCompiler._failure(
              'm.compilePivotAggregateUnsupported',
              call.span,
            );
          }
          args['aggregate'] = _text(aggregate);
        }
        return _step(stepId, 'pivot', args, inputRef);
      case 'Unpivot':
        if (options.length != 3 ||
            options[0] is! MList ||
            options[1] is! MLiteral ||
            options[2] is! MLiteral ||
            (options[1] as MLiteral).kind != MLiteralKind.text ||
            (options[2] as MLiteral).kind != MLiteralKind.text) {
          return MTransformPlanCompiler._failure(
            'm.compileUnpivotShapeUnsupported',
            call.span,
          );
        }
        final valueNames = _stringList(options[0]);
        final valueIds = _columnIds(valueNames);
        final keys = _allColumnIdsExcept(valueIds.toSet());
        if (keys.isEmpty) {
          return MTransformPlanCompiler._failure(
            'm.compileUnpivotKeysRequired',
            call.span,
          );
        }
        final valueTypes = <String?>{
          for (final name in valueNames) logicalTypesByName[name],
        };
        if (valueTypes.length != 1 || valueTypes.single == null) {
          return MTransformPlanCompiler._failure(
            'm.compileUnpivotTypeBindingRequired',
            call.span,
          );
        }
        final attributeName = (options[1] as MLiteral).value as String;
        final valueName = (options[2] as MLiteral).value as String;
        if (attributeName == valueName) {
          return MTransformPlanCompiler._failure(
            'm.compileDuplicateOutputColumn',
            call.span,
          );
        }
        return _step(stepId, 'unpivot', {
          'keyColumnIds': _textList(keys),
          'valueColumnIds': _textList(valueIds),
          'attributeOutput': _outputColumn(stepId, attributeName, 'text'),
          'valueOutput': _outputColumn(stepId, valueName, valueTypes.single!),
          'includeNulls': _boolean(false),
        }, inputRef);
      default:
        return MTransformPlanCompiler._failure(
          'm.compileUnsupportedOperator',
          call.span,
        );
    }
  }

  TransformStep _multiInputStep(
    String id,
    String operator,
    Map<String, TransformArgument> args,
    List<TransformInputRef> inputs,
  ) => TransformStep.structured(
    id: id,
    operator: operator,
    structuredArgs: args,
    inputRefs: inputs,
  );
}
