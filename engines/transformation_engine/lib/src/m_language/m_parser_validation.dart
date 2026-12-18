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
    'type integer',
    'type number',
    'type text',
    'type logical',
    'type datetime',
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

  void _validateExpressionShape(
    MExpression expression, {
    bool allowEach = false,
  }) {
    switch (expression) {
      case MEach(:final body, :final span):
        if (!allowEach || !_isSupportedPredicate(body)) {
          _failAt(
            'operator.unsupportedPredicate',
            'each is only allowed as one simple SelectRows predicate.',
            span,
          );
        }
        _validateExpressionShape(body);
        break;
      case MTableCall(:final function, :final args):
        for (var index = 0; index < args.length; index++) {
          _validateExpressionShape(
            args[index],
            allowEach: function == 'SelectRows' && index == 1,
          );
        }
        break;
      case MList(:final values):
        for (final value in values) {
          _validateExpressionShape(value);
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
      case MLiteral() || MIdentifier() || MFieldReference():
        break;
    }
  }
}
