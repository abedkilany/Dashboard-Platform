part of 'm_parser.dart';

const _approvedMFunctionNames = <String>{
  'List.Sum',
  'List.Min',
  'List.Max',
  'List.Count',
  'Table.RowCount',
  'Splitter.SplitTextByDelimiter',
  'Combiner.CombineTextByDelimiter',
};

mixin _MParserExpressions on _MParserStateBase {
  MExpression _parseExpression() => _parseOr();

  MExpression _parseOr() {
    var expression = _parseAnd();
    while (_matchWord('or')) {
      final operator = _previous.lexeme;
      final right = _parseAnd();
      expression = MBinary(
        span: _spanToken(expression.span, right.span),
        operator: operator,
        left: expression,
        right: right,
      );
    }
    return expression;
  }

  MExpression _parseAnd() {
    var expression = _parseComparison();
    while (_matchWord('and')) {
      final operator = _previous.lexeme;
      final right = _parseComparison();
      expression = MBinary(
        span: _spanToken(expression.span, right.span),
        operator: operator,
        left: expression,
        right: right,
      );
    }
    return expression;
  }

  MExpression _parseComparison() {
    var expression = _parseAdditive();
    while (_matchAnySymbol({'=', '<>', '<', '<=', '>', '>='})) {
      final operator = _previous.lexeme;
      final right = _parseAdditive();
      expression = MBinary(
        span: _spanToken(expression.span, right.span),
        operator: operator,
        left: expression,
        right: right,
      );
    }
    return expression;
  }

  MExpression _parseAdditive() {
    var expression = _parseMultiplicative();
    while (_matchAnySymbol({'+', '-'})) {
      final operator = _previous.lexeme;
      final right = _parseMultiplicative();
      expression = MBinary(
        span: _spanToken(expression.span, right.span),
        operator: operator,
        left: expression,
        right: right,
      );
    }
    return expression;
  }

  MExpression _parseMultiplicative() {
    var expression = _parseUnary();
    while (_matchAnySymbol({'*', '/'})) {
      final operator = _previous.lexeme;
      final right = _parseUnary();
      expression = MBinary(
        span: _spanToken(expression.span, right.span),
        operator: operator,
        left: expression,
        right: right,
      );
    }
    return expression;
  }

  MExpression _parseUnary() {
    if (_matchWord('not')) {
      final operator = _previous;
      final operand = _nested(_parseUnary);
      return MUnary(
        span: _span(operator, _previous),
        operator: operator.lexeme,
        operand: operand,
      );
    }
    if (_matchAnySymbol({'+', '-'})) {
      final operator = _previous;
      final operand = _nested(_parseUnary);
      if (operand is MLiteral && operand.kind == MLiteralKind.number) {
        final value = operand.value;
        final signed = switch (value) {
          int number => operator.lexeme == '-' ? -number : number,
          String number =>
            operator.lexeme == '+'
                ? number
                : number.startsWith('-')
                ? number.substring(1)
                : '-$number',
          _ => null,
        };
        if (signed != null) {
          return MLiteral(
            span: _span(operator, _previous),
            value: signed,
            kind: MLiteralKind.number,
          );
        }
      }
      return MUnary(
        span: _span(operator, _previous),
        operator: operator.lexeme,
        operand: operand,
      );
    }
    if (_matchWord('each')) {
      final start = _previous;
      final body = _nested(_parseExpression);
      return MEach(span: _span(start, _previous), body: body);
    }
    return _parsePrimary();
  }

  MExpression _parsePrimary() {
    if (_match(MTokenKind.text)) {
      return MLiteral(
        span: _previous.span,
        value: _previous.lexeme,
        kind: MLiteralKind.text,
      );
    }
    if (_match(MTokenKind.number)) {
      return MLiteral(
        span: _previous.span,
        value: _previous.lexeme,
        kind: MLiteralKind.number,
      );
    }
    if (_matchWord('null')) {
      return MLiteral(
        span: _previous.span,
        value: null,
        kind: MLiteralKind.nullValue,
      );
    }
    if (_matchWord('true') || _matchWord('false')) {
      return MLiteral(
        span: _previous.span,
        value: _previous.lexeme == 'true',
        kind: MLiteralKind.boolean,
      );
    }
    if (_matchIdentifier('#date')) return _parseDate(false, _previous);
    if (_matchIdentifier('#datetime')) return _parseDate(true, _previous);
    if (_peek().kind == MTokenKind.identifier &&
        _peek().lexeme == 'Table' &&
        _checkSymbolAt(1, '.') &&
        _checkIdentifierAt(2, 'RowCount')) {
      final start = _advance();
      _advance();
      final function = _advance();
      return _parseApprovedFunctionCall(start, 'Table.${function.lexeme}');
    }
    if (_matchIdentifier('Table')) return _parseTableCall(_previous);
    if (_matchSymbol('(')) {
      final start = _previous;
      final expression = _nested(_parseExpression);
      final end = _expectSymbol(')');
      return _withSpan(expression, _span(start, end));
    }
    if (_matchSymbol('{')) return _parseList(_previous);
    if (_matchSymbol('[')) return _parseRecordOrField(_previous);
    if (_match(MTokenKind.identifier)) {
      final start = _previous;
      var name = _previous.lexeme;
      if (_matchSymbol('.')) {
        name = '$name.${_expectIdentifier().lexeme}';
      } else if (name == 'type' && _peek().kind == MTokenKind.identifier) {
        name = 'type ${_advance().lexeme}';
      }
      if (_approvedMFunctionNames.contains(name) && _checkSymbol('(')) {
        return _parseApprovedFunctionCall(start, name);
      }
      return MIdentifier(span: _previous.span, name: name);
    }
    _fail(
      'syntax.unexpectedToken',
      'Expected a supported M expression.',
      _peek(),
    );
  }

  MFunctionCall _parseApprovedFunctionCall(MToken start, String function) {
    _expectSymbol('(');
    final args = <MExpression>[];
    if (!_checkSymbol(')')) {
      do {
        if (args.length >= 8) {
          _fail(
            'budget.argumentCount',
            'Approved function call exceeds the argument limit.',
            _peek(),
          );
        }
        args.add(_nested(_parseExpression));
      } while (_matchSymbol(','));
    }
    final end = _expectSymbol(')');
    return MFunctionCall(
      span: _span(start, end),
      function: function,
      args: args,
    );
  }
}
