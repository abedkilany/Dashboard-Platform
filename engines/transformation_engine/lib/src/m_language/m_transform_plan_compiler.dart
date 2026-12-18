import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';
import 'm_syntax.dart';

/// Compiles the fully reviewed M subset to persisted TransformPlan V2. Column
/// names must resolve to stable IDs from the current validated schema.
final class MTransformPlanCompiler {
  MTransformPlanCompiler({required Map<String, ColumnId> columnIdsByName})
    : columnIdsByName = Map.unmodifiable(columnIdsByName);

  final Map<String, ColumnId> columnIdsByName;

  MPlanCompilationResult compile(MQuery query, {required int revision}) {
    try {
      final refs = <String, TransformInputRef>{
        'Source': const TransformInputRef(
          kind: TransformInputKind.source,
          id: 'Source',
        ),
      };
      final steps = <TransformStep>[];
      for (final binding in query.bindings) {
        switch (binding.value) {
          case MIdentifier(:final name):
            final reference = refs[name];
            if (reference == null) {
              return _failure('m.compileUnknownInput', binding.span);
            }
            refs[binding.name] = reference;
          case MTableCall():
            final compiled = _compileCall(
              binding.name,
              binding.value as MTableCall,
              refs,
            );
            if (compiled is MPlanCompilationResult) return compiled;
            final step = compiled as TransformStep;
            final descriptor = TransformOperatorCatalog.forId(step.operator);
            if (descriptor == null || descriptor.validate(step) != null) {
              return _failure('m.compileOperatorArguments', binding.span);
            }
            steps.add(step);
            refs[binding.name] = TransformInputRef(
              kind: TransformInputKind.step,
              id: binding.name,
            );
          default:
            return _failure('m.compileUnsupportedExpression', binding.span);
        }
      }
      final result = query.result;
      if (result is! MIdentifier || !refs.containsKey(result.name)) {
        return _failure('m.compileResultMustBeTable', result.span);
      }
      return MPlanCompilationResult.success(
        TransformPlan(
          schemaVersion: 2,
          revision: revision,
          declaredInputs: const ['Source'],
          steps: steps,
        ),
      );
    } on TransformProtocolException catch (error) {
      return MPlanCompilationResult.failure(
        MParseDiagnostic(
          code: error.code,
          message: 'M query could not be compiled safely.',
          span: _emptySpan,
        ),
      );
    } on ArgumentError {
      return MPlanCompilationResult.failure(
        MParseDiagnostic(
          code: 'm.compileInvalidPlan',
          message: 'M query could not be compiled safely.',
          span: _emptySpan,
        ),
      );
    }
  }

  Object _compileCall(
    String stepId,
    MTableCall call,
    Map<String, TransformInputRef> refs,
  ) {
    if (call.args.isEmpty || call.args.first is! MIdentifier) {
      return _failure('m.compileInputRequired', call.span);
    }
    final inputName = (call.args.first as MIdentifier).name;
    final inputRef = refs[inputName];
    if (inputRef == null) return _failure('m.compileUnknownInput', call.span);
    final options = call.args.skip(1).toList();
    switch (call.function) {
      case 'SelectColumns':
        if (options.length != 1) return _failure('m.compileArity', call.span);
        final ids = _columnIds(_stringList(options.single));
        return _step(stepId, 'selectColumns', {
          'columnIds': _textList(ids),
        }, inputRef);
      case 'RenameColumns':
        if (options.length != 1) return _failure('m.compileArity', call.span);
        final pairs = _pairs(options.single);
        final renames = <String, TransformArgument>{};
        for (final pair in pairs) {
          final columnId = _columnId(pair.$1);
          if (renames.containsKey(columnId)) {
            return _failure('m.compileDuplicateColumn', call.span);
          }
          renames[columnId] = _text(pair.$2);
        }
        return _step(stepId, 'renameColumns', {
          'renames': RecordTransformArgument(renames),
        }, inputRef);
      case 'SelectRows':
        if (options.length != 1 || options.single is! MEach) {
          return _failure('m.compilePredicateRequired', call.span);
        }
        final predicate = _predicate((options.single as MEach).body);
        return _step(stepId, 'filterRows', {'predicate': predicate}, inputRef);
      case 'Distinct':
        if (options.isEmpty || options.length > 1) {
          return _failure('m.compileArity', call.span);
        }
        final ids = _columnIds(_stringList(options.single));
        return _step(stepId, 'distinctRows', {
          'keyColumnIds': _textList(ids),
        }, inputRef);
      case 'SelectRowsWithErrors':
        if (options.length > 1) return _failure('m.compileArity', call.span);
        final args = <String, TransformArgument>{};
        if (options.isNotEmpty) {
          args['columnIds'] = _textList(
            _columnIds(_stringList(options.single)),
          );
        }
        return _step(stepId, 'selectRowsWithErrors', args, inputRef);
      case 'Profile':
        if (options.isNotEmpty || columnIdsByName.isEmpty) {
          return _failure('m.compileProfileColumnsRequired', call.span);
        }
        final ids = columnIdsByName.values.toSet().toList()..sort();
        return _step(stepId, 'profile', {
          'columnIds': _textList(ids),
        }, inputRef);
      case 'Sort':
        if (options.length != 1) return _failure('m.compileArity', call.span);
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
              'nullsFirst': const ScalarTransformArgument(BooleanValue(true)),
            }),
          );
        }
        return _step(stepId, 'sortRows', {
          'keys': ListTransformArgument(keys),
        }, inputRef);
      default:
        return _failure('m.compileUnsupportedOperator', call.span);
    }
  }

  TransformStep _step(
    String id,
    String operator,
    Map<String, TransformArgument> args,
    TransformInputRef input,
  ) => TransformStep.structured(
    id: id,
    operator: operator,
    structuredArgs: args,
    inputRefs: [input],
  );

  List<String> _columnIds(List<String> names) {
    final ids = <String>[];
    for (final name in names) {
      ids.add(_columnId(name));
    }
    if (ids.isEmpty || ids.toSet().length != ids.length) {
      throw const TransformProtocolException('m.compileInvalidColumns');
    }
    return ids;
  }

  String _columnId(String name) {
    final id = columnIdsByName[name];
    if (id == null || id.isEmpty) {
      throw const TransformProtocolException('m.compileUnknownColumn');
    }
    return id;
  }

  static List<String> _stringList(MExpression expression) {
    if (expression is! MList || expression.values.isEmpty) {
      throw const TransformProtocolException('m.compileListRequired');
    }
    return <String>[
      for (final item in expression.values)
        if (item is MLiteral && item.kind == MLiteralKind.text)
          item.value as String
        else
          throw const TransformProtocolException('m.compileTextRequired'),
    ];
  }

  static List<(String, String)> _pairs(MExpression expression) {
    if (expression is! MList || expression.values.isEmpty) {
      throw const TransformProtocolException('m.compilePairListRequired');
    }
    return <(String, String)>[
      for (final item in expression.values)
        if (item is MList &&
            item.values.length == 2 &&
            item.values[0] is MLiteral &&
            (item.values[0] as MLiteral).kind == MLiteralKind.text &&
            item.values[1] is MLiteral &&
            (item.values[1] as MLiteral).kind == MLiteralKind.text)
          (
            (item.values[0] as MLiteral).value as String,
            (item.values[1] as MLiteral).value as String,
          )
        else if (item is MList &&
            item.values.length == 2 &&
            item.values[0] is MLiteral &&
            (item.values[0] as MLiteral).kind == MLiteralKind.text &&
            item.values[1] is MIdentifier)
          (
            (item.values[0] as MLiteral).value as String,
            (item.values[1] as MIdentifier).name,
          )
        else
          throw const TransformProtocolException('m.compilePairInvalid'),
    ];
  }

  TransformArgument _predicate(MExpression expression) {
    switch (expression) {
      case MBinary(operator: 'and', :final left, :final right):
        return RecordTransformArgument({
          'op': _text('and'),
          'args': ListTransformArgument([_predicate(left), _predicate(right)]),
        });
      case MBinary(operator: 'or', :final left, :final right):
        return RecordTransformArgument({
          'op': _text('or'),
          'args': ListTransformArgument([_predicate(left), _predicate(right)]),
        });
      case MUnary(operator: 'not', :final operand):
        return RecordTransformArgument({
          'op': _text('not'),
          'arg': _predicate(operand),
        });
      case MBinary(
        :final operator,
        left: MFieldReference(:final name),
        right: MLiteral(:final kind, :final value),
      ):
        final columnId = _columnId(name);
        if (kind == MLiteralKind.nullValue && operator == '=') {
          return RecordTransformArgument({
            'op': _text('isNull'),
            'columnId': _text(columnId),
          });
        }
        if (kind == MLiteralKind.nullValue && operator == '<>') {
          return RecordTransformArgument({
            'op': _text('isNotNull'),
            'columnId': _text(columnId),
          });
        }
        final op = switch (operator) {
          '=' => 'eq',
          '<>' => 'ne',
          '<' => 'lt',
          '<=' => 'lte',
          '>' => 'gt',
          '>=' => 'gte',
          _ => throw const TransformProtocolException('m.compilePredicateOp'),
        };
        return RecordTransformArgument({
          'op': _text(op),
          'columnId': _text(columnId),
          'value': ScalarTransformArgument(_typedScalar(kind, value)),
        });
      default:
        throw const TransformProtocolException('m.compilePredicateUnsupported');
    }
  }

  static TypedValue _typedScalar(MLiteralKind kind, Object? value) =>
      switch (kind) {
        MLiteralKind.nullValue => const NullValue(),
        MLiteralKind.boolean => BooleanValue(value as bool),
        MLiteralKind.number => _number(value),
        MLiteralKind.text => TextValue(value as String),
        MLiteralKind.date => DateTimeValue(
          _date(value as MTemporalValue, false),
        ),
        MLiteralKind.datetime => DateTimeValue(
          _date(value as MTemporalValue, true),
        ),
      };

  static TypedValue _number(Object? value) {
    final text = value.toString();
    final integer = int.tryParse(text);
    if (integer != null) return IntegerValue(integer);
    if (!RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$').hasMatch(text)) {
      throw const TransformProtocolException('m.compileNumberInvalid');
    }
    return DecimalValue(text);
  }

  static DateTime _date(MTemporalValue value, bool hasTime) {
    final parts = value.parts;
    return DateTime.utc(
      parts[0],
      parts[1],
      parts[2],
      hasTime ? parts[3] : 0,
      hasTime ? parts[4] : 0,
      hasTime ? parts[5] : 0,
    );
  }

  static TransformArgument _text(String value) =>
      ScalarTransformArgument(TextValue(value));

  static TransformArgument _textList(List<String> values) =>
      ListTransformArgument(values.map(_text));

  static MPlanCompilationResult _failure(String code, MSourceSpan span) =>
      MPlanCompilationResult.failure(
        MParseDiagnostic(
          code: code,
          message: 'M query could not be compiled safely.',
          span: span,
        ),
      );

  static const MSourceSpan _emptySpan = MSourceSpan(
    startOffset: 0,
    endOffset: 0,
    line: 1,
    column: 1,
  );
}

final class MPlanCompilationResult {
  MPlanCompilationResult._({this.plan, required this.diagnostics});

  factory MPlanCompilationResult.success(TransformPlan plan) =>
      MPlanCompilationResult._(plan: plan, diagnostics: const []);

  factory MPlanCompilationResult.failure(MParseDiagnostic diagnostic) =>
      MPlanCompilationResult._(diagnostics: [diagnostic]);

  final TransformPlan? plan;
  final List<MParseDiagnostic> diagnostics;
  bool get isSuccess => plan != null && diagnostics.isEmpty;
}
