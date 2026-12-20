part of 'm_parser.dart';

mixin _MParserValidation on _MParserStateBase {
  void _validateReferences(List<MLetBinding> bindings, MExpression result) {
    final seen = <String>{...sourceNames};
    for (final binding in bindings) {
      _visitReferences(binding.value, (name, span) {
        if (!seen.contains(name)) {
          _failAt(
            'name.unknownBinding',
            'Reference must name the input or an earlier binding.',
            span,
          );
        }
      });
      seen.add(binding.name);
    }
    _visitReferences(result, (name, span) {
      if (!seen.contains(name)) {
        _failAt(
          'name.unknownBinding',
          'Final expression references an unknown binding.',
          span,
        );
      }
    });
  }

  void _visitReferences(
    MExpression expression,
    void Function(String, MSourceSpan) visit,
  ) {
    switch (expression) {
      case MIdentifier(:final name, :final span):
        if (!_isBuiltInIdentifier(name)) visit(name, span);
        break;
      case MList(:final values):
        for (final value in values) {
          _visitReferences(value, visit);
        }
        break;
      case MRecord(:final fields):
        for (final field in fields) {
          _visitReferences(field.value, visit);
        }
        break;
      case MTableCall(:final args):
        for (final arg in args) {
          _visitReferences(arg, visit);
        }
        break;
      case MFunctionCall(:final args):
        for (final arg in args) {
          _visitReferences(arg, visit);
        }
        break;
      case MEach(:final body):
        _visitReferences(body, visit);
        break;
      case MBinary(:final left, :final right):
        _visitReferences(left, visit);
        _visitReferences(right, visit);
        break;
      case MUnary(:final operand):
        _visitReferences(operand, visit);
        break;
      case MLiteral() || MFieldReference():
        break;
    }
  }

  bool _isBuiltInIdentifier(String name) => const {
    'Order.Ascending',
    'Order.Descending',
    'Int64.Type',
    'Decimal.Type',
    'Text.Type',
    'Logical.Type',
    'DateTime.Type',
    'Date.Type',
    'Time.Type',
    'type integer',
    'type number',
    'type text',
    'type logical',
    'type datetime',
    'type date',
    'type time',
    'Replacer.ReplaceValue',
    'List.Sum',
    'List.Min',
    'List.Max',
    'List.Count',
    'Table.RowCount',
    '_',
    'QuoteStyle.None',
    'JoinKind.Inner',
    'JoinKind.LeftOuter',
    'JoinKind.RightOuter',
    'JoinKind.FullOuter',
    'Comparer.Ordinal',
  }.contains(name);

  bool _isSupportedPredicate(MExpression expression) => switch (expression) {
    MBinary(:final operator, :final left, :final right) =>
      operator == 'and' || operator == 'or'
          ? _isSupportedPredicate(left) && _isSupportedPredicate(right)
          : const {'=', '<>', '<', '<=', '>', '>='}.contains(operator) &&
                left is MFieldReference &&
                right is MLiteral,
    MUnary(operator: 'not', operand: final operand) => _isSupportedPredicate(
      operand,
    ),
    _ => false,
  };

  bool _isSupportedAggregate(MExpression expression) => switch (expression) {
    MFunctionCall(:final function, :final args) => switch ((function, args)) {
      (
        'List.Sum' || 'List.Min' || 'List.Max' || 'List.Count',
        [MFieldReference()],
      ) =>
        true,
      ('Table.RowCount', [MIdentifier(name: '_')]) => true,
      _ => false,
    },
    _ => false,
  };

  void _validateExpressionShape(
    MExpression expression, {
    bool allowEach = false,
    bool allowAggregateEach = false,
    bool allowSplitter = false,
    bool allowCombiner = false,
  }) {
    switch (expression) {
      case MEach(:final body, :final span):
        final predicate = allowEach && _isSupportedPredicate(body);
        final aggregate = allowAggregateEach && _isSupportedAggregate(body);
        if (!predicate && !aggregate) {
          _failAt(
            'operator.unsupportedPredicate',
            'each is outside the supported filter or group aggregate subset.',
            span,
          );
        }
        if (aggregate && body is MFunctionCall) {
          for (final argument in body.args) {
            _validateExpressionShape(argument);
          }
        } else {
          _validateExpressionShape(body);
        }
        break;
      case MTableCall(:final function, :final args):
        for (var index = 0; index < args.length; index++) {
          _validateExpressionShape(
            args[index],
            allowEach: function == 'SelectRows' && index == 1,
            allowAggregateEach: function == 'Group' && index == 2,
            allowSplitter: function == 'SplitColumn' && index == 2,
            allowCombiner: function == 'CombineColumns' && index == 2,
          );
        }
        break;
      case MList(:final values):
        for (final value in values) {
          _validateExpressionShape(
            value,
            allowAggregateEach: allowAggregateEach,
            allowSplitter: allowSplitter,
            allowCombiner: allowCombiner,
          );
        }
        break;
      case MRecord(:final fields):
        for (final field in fields) {
          _validateExpressionShape(field.value);
        }
        break;
      case MBinary(:final left, :final right):
        _validateExpressionShape(left);
        _validateExpressionShape(right);
        break;
      case MUnary(:final operand):
        _validateExpressionShape(operand);
        break;
      case MFunctionCall(:final function, :final args, :final span):
        final helper =
            (function == 'Splitter.SplitTextByDelimiter' && allowSplitter) ||
            (function == 'Combiner.CombineTextByDelimiter' && allowCombiner);
        if (helper) {
          final expected =
              args.length == 1 ||
              (args.length == 2 &&
                  args[1] is MIdentifier &&
                  (args[1] as MIdentifier).name == 'QuoteStyle.None');
          if (!expected ||
              args.isEmpty ||
              args[0] is! MLiteral ||
              (args[0] as MLiteral).kind != MLiteralKind.text) {
            _failAt(
              'operator.helperArgumentsUnsupported',
              'Only literal delimiter helpers with QuoteStyle.None are supported.',
              span,
            );
          }
        } else {
          _failAt(
            'operator.unsupportedFunctionCall',
            'Function calls are only supported in reviewed operator arguments.',
            span,
          );
        }
      case MLiteral() || MIdentifier() || MFieldReference():
        break;
    }
  }
}
