part of 'm_tokenizer.dart';

mixin _MTokenizerScanner on _MTokenizerState {
  List<MToken> scan() {
    if (utf8.encode(source).length > maxSourceBytes) {
      throw MTokenizationException(
        MParseDiagnostic(
          code: 'budget.sourceBytes',
          message: 'M source exceeds the configured byte limit.',
          span: const MSourceSpan(
            startOffset: 0,
            endOffset: 0,
            line: 1,
            column: 1,
          ),
        ),
      );
    }
    while (!_atEnd) {
      final current = _peek();
      if (_isWhitespace(current)) {
        _advance();
        continue;
      }
      if (_isIdentifierStart(current)) {
        _identifier();
      } else if (_isDigit(current)) {
        _number();
      } else if (current == '"') {
        _text();
      } else if (current == '#') {
        _dateKeyword();
      } else {
        _symbol();
      }
      if (_tokens.length > maxTokens) {
        _fail(
          'budget.tokenCount',
          'M source exceeds the token limit.',
          _codePointOffset,
        );
      }
    }
    _tokens.add(
      MToken(
        kind: MTokenKind.end,
        lexeme: '',
        offset: _codePointOffset,
        endOffset: _codePointOffset,
        line: _line,
        column: _column,
      ),
    );
    return List.unmodifiable(_tokens);
  }

  void _identifier() {
    final startUnit = _offset;
    final start = _codePointOffset;
    final line = _line;
    final column = _column;
    _advance();
    while (!_atEnd && _isIdentifierPart(_peek())) {
      _advance();
    }
    _add(
      MTokenKind.identifier,
      source.substring(startUnit, _offset),
      start,
      line,
      column,
    );
  }

  void _dateKeyword() {
    final startUnit = _offset;
    final start = _codePointOffset;
    final line = _line;
    final column = _column;
    _advance();
    while (!_atEnd && _isLetter(_peek())) {
      _advance();
    }
    final text = source.substring(startUnit, _offset);
    if (text != '#date' && text != '#datetime') {
      _fail(
        'syntax.unexpectedToken',
        'Unsupported M literal.',
        start,
        line,
        column,
      );
    }
    _add(MTokenKind.identifier, text, start, line, column);
  }

  void _number() {
    final startUnit = _offset;
    final start = _codePointOffset;
    final line = _line;
    final column = _column;
    while (!_atEnd && _isDigit(_peek())) {
      _advance();
    }
    if (!_atEnd && _peek() == '.' && _isDigit(_peekNext())) {
      _advance();
      while (!_atEnd && _isDigit(_peek())) {
        _advance();
      }
    }
    if (!_atEnd && (_peek() == 'e' || _peek() == 'E')) {
      _fail(
        'syntax.unsupportedNumber',
        'Exponent notation is outside the approved numeric grammar.',
        _codePointOffset,
        _line,
        _column,
      );
    }
    final lexeme = source.substring(startUnit, _offset);
    final integerPart = lexeme.split('.').first;
    if (integerPart.length > 1 && integerPart.startsWith('0')) {
      _fail(
        'syntax.nonCanonicalNumber',
        'Numeric literals cannot contain leading integer zeroes.',
        start,
        line,
        column,
      );
    }
    _add(MTokenKind.number, lexeme, start, line, column);
  }

  void _text() {
    final start = _codePointOffset;
    final line = _line;
    final column = _column;
    _advance();
    final value = StringBuffer();
    while (!_atEnd) {
      final char = _peek();
      if (char == '"') {
        _advance();
        if (!_atEnd && _peek() == '"') {
          value.write('"');
          _advance();
          continue;
        }
        final text = value.toString();
        if (utf8.encode(text).length > maxTextBytes) {
          _fail(
            'budget.textBytes',
            'M text literal exceeds the byte limit.',
            start,
            line,
            column,
          );
        }
        _add(MTokenKind.text, text, start, line, column);
        return;
      }
      value.write(char);
      _advance();
    }
    _fail(
      'syntax.unterminatedText',
      'Text literal is not terminated.',
      start,
      line,
      column,
    );
  }

  void _symbol() {
    final start = _codePointOffset;
    final line = _line;
    final column = _column;
    final char = _advance();
    var symbol = char;
    if (!_atEnd) {
      final pair = '$char${_peek()}';
      if (const {'<=', '>=', '<>'}.contains(pair)) {
        symbol = pair;
        _advance();
      }
    }
    if (!const {
      '=',
      ',',
      '(',
      ')',
      '{',
      '}',
      '[',
      ']',
      '.',
      '+',
      '-',
      '*',
      '/',
      '<',
      '>',
      '<=',
      '>=',
      '<>',
    }.contains(symbol)) {
      _fail(
        'syntax.unexpectedToken',
        'Unsupported token.',
        start,
        line,
        column,
      );
    }
    _add(MTokenKind.symbol, symbol, start, line, column);
  }
}
