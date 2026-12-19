part of 'm_parser.dart';

abstract class _MParserStateBase {
  _MParserStateBase({
    required this.tokens,
    required this.maxNesting,
    required this.maxBindings,
    required this.sourceNames,
    required this.allowedTableFunctions,
  });

  final List<MToken> tokens;
  final int maxNesting;
  final int maxBindings;
  final Set<String> sourceNames;
  final Set<String> allowedTableFunctions;
  final Set<String> _knownBindings = {};
  int _cursor = 0;
  int _depth = 0;

  MExpression _parseExpression();
  MExpression _parseDate(bool hasTime, MToken start);
  MExpression _parseList(MToken start);
  MExpression _parseRecordOrField(MToken start);
  MExpression _parseTableCall(MToken table);
  bool _isSupportedPredicate(MExpression expression);

  MExpression _nested(MExpression Function() parse) {
    _depth++;
    if (_depth > maxNesting) {
      _fail(
        'budget.nesting',
        'M expression exceeds the nesting limit.',
        _peek(),
      );
    }
    try {
      return parse();
    } finally {
      _depth--;
    }
  }

  MExpression _withSpan(MExpression expression, MSourceSpan span) =>
      switch (expression) {
        MLiteral(:final value, :final kind) => MLiteral(
          span: span,
          value: value,
          kind: kind,
        ),
        MIdentifier(:final name) => MIdentifier(span: span, name: name),
        MList(:final values) => MList(span: span, values: values),
        MRecord(:final fields) => MRecord(span: span, fields: fields),
        MFieldReference(:final name) => MFieldReference(span: span, name: name),
        MTableCall(:final function, :final args) => MTableCall(
          span: span,
          function: function,
          args: args,
        ),
        MFunctionCall(:final function, :final args) => MFunctionCall(
          span: span,
          function: function,
          args: args,
        ),
        MEach(:final body) => MEach(span: span, body: body),
        MBinary(:final operator, :final left, :final right) => MBinary(
          span: span,
          operator: operator,
          left: left,
          right: right,
        ),
        MUnary(:final operator, :final operand) => MUnary(
          span: span,
          operator: operator,
          operand: operand,
        ),
      };

  bool _match(MTokenKind kind) {
    if (_peek().kind != kind) return false;
    _advance();
    return true;
  }

  bool _matchWord(String value) {
    if (_peek().kind != MTokenKind.identifier || _peek().lexeme != value)
      return false;
    _advance();
    return true;
  }

  bool _matchIdentifier(String value) {
    if (_peek().kind != MTokenKind.identifier || _peek().lexeme != value)
      return false;
    _advance();
    return true;
  }

  bool _matchSymbol(String value) {
    if (_peek().kind != MTokenKind.symbol || _peek().lexeme != value)
      return false;
    _advance();
    return true;
  }

  bool _matchAnySymbol(Set<String> values) {
    if (_peek().kind != MTokenKind.symbol || !values.contains(_peek().lexeme))
      return false;
    _advance();
    return true;
  }

  bool _checkSymbol(String value) =>
      _peek().kind == MTokenKind.symbol && _peek().lexeme == value;

  bool _checkSymbolAt(int lookahead, String value) =>
      _cursor + lookahead < tokens.length &&
      tokens[_cursor + lookahead].kind == MTokenKind.symbol &&
      tokens[_cursor + lookahead].lexeme == value;

  bool _checkIdentifierAt(int lookahead, String value) =>
      _cursor + lookahead < tokens.length &&
      tokens[_cursor + lookahead].kind == MTokenKind.identifier &&
      tokens[_cursor + lookahead].lexeme == value;

  MToken _expectWord(String value) {
    if (_peek().kind == MTokenKind.identifier && _peek().lexeme == value)
      return _advance();
    _fail('syntax.expectedToken', 'Expected $value.', _peek());
  }

  MToken _expectSymbol(String value) {
    if (_checkSymbol(value)) return _advance();
    _fail('syntax.expectedToken', 'Expected $value.', _peek());
  }

  MToken _expectIdentifier() {
    if (_peek().kind == MTokenKind.identifier && !_isKeyword(_peek().lexeme))
      return _advance();
    _fail('syntax.expectedIdentifier', 'Expected an identifier.', _peek());
  }

  MToken _expect(MTokenKind kind, String message) {
    if (_peek().kind == kind) return _advance();
    _fail('syntax.expectedToken', message, _peek());
  }

  bool _isKeyword(String value) => const {
    'let',
    'in',
    'each',
    'and',
    'or',
    'not',
    'true',
    'false',
    'null',
  }.contains(value);

  void _expectEnd() {
    if (_peek().kind != MTokenKind.end) {
      _fail('syntax.unexpectedToken', 'Unexpected trailing M input.', _peek());
    }
  }

  MToken get _previous => tokens[_cursor - 1];
  MToken _peek() => tokens[_cursor];
  MToken _advance() => tokens[_cursor++];

  MSourceSpan _span(MToken start, MToken end) => MSourceSpan(
    startOffset: start.offset,
    endOffset: end.endOffset,
    line: start.line,
    column: start.column,
  );

  MSourceSpan _spanToken(MSourceSpan start, MSourceSpan end) => MSourceSpan(
    startOffset: start.startOffset,
    endOffset: end.endOffset,
    line: start.line,
    column: start.column,
  );

  Never _fail(String code, String message, MToken token) =>
      throw _MParseException(
        MParseDiagnostic(code: code, message: message, span: token.span),
      );

  Never _failAt(String code, String message, MSourceSpan span) =>
      throw _MParseException(
        MParseDiagnostic(code: code, message: message, span: span),
      );
}
