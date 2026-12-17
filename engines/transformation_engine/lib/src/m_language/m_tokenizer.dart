import 'dart:convert';

import 'm_syntax.dart';
import 'm_token.dart';

/// A bounded scanner. It has no filesystem, network, or evaluation hooks.
final class MTokenizer {
  MTokenizer(
    this.source, {
    this.maxSourceBytes = 262144,
    this.maxTokens = 16384,
    this.maxTextBytes = 65536,
  });

  final String source;
  final int maxSourceBytes;
  final int maxTokens;
  final int maxTextBytes;
  final List<MToken> _tokens = [];
  int _offset = 0;
  int _codePointOffset = 0;
  int _line = 1;
  int _column = 1;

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
        _fail('budget.tokenCount', 'M source exceeds the token limit.', _codePointOffset);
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
    _add(MTokenKind.identifier, source.substring(startUnit, _offset), start, line, column);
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
      _fail('syntax.unexpectedToken', 'Unsupported M literal.', start, line, column);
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
          _fail('budget.textBytes', 'M text literal exceeds the byte limit.', start, line, column);
        }
        _add(MTokenKind.text, text, start, line, column);
        return;
      }
      value.write(char);
      _advance();
    }
    _fail('syntax.unterminatedText', 'Text literal is not terminated.', start, line, column);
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
      '=', ',', '(', ')', '{', '}', '[', ']', '.', '+', '-', '*', '/',
      '<', '>', '<=', '>=', '<>',
    }.contains(symbol)) {
      _fail('syntax.unexpectedToken', 'Unsupported token.', start, line, column);
    }
    _add(MTokenKind.symbol, symbol, start, line, column);
  }

  void _add(MTokenKind kind, String lexeme, int start, int line, int column) {
    _tokens.add(
      MToken(
        kind: kind,
        lexeme: lexeme,
        offset: start,
        endOffset: _codePointOffset,
        line: line,
        column: column,
      ),
    );
  }

  Never _fail(String code, String message, int offset, [int? line, int? column]) {
    throw MTokenizationException(
      MParseDiagnostic(
        code: code,
        message: message,
        span: MSourceSpan(
          startOffset: offset,
          endOffset: offset < source.runes.length ? offset + 1 : offset,
          line: line ?? _line,
          column: column ?? _column,
        ),
      ),
    );
  }

  bool get _atEnd => _offset >= source.length;
  String _peek() => source[_offset];
  String _peekNext() => _offset + 1 < source.length ? source[_offset + 1] : '\u0000';

  String _advance() {
    final first = source.codeUnitAt(_offset);
    final hasPair = first >= 0xD800 && first <= 0xDBFF &&
        _offset + 1 < source.length &&
        source.codeUnitAt(_offset + 1) >= 0xDC00 &&
        source.codeUnitAt(_offset + 1) <= 0xDFFF;
    final codePoint = hasPair
        ? 0x10000 + ((first - 0xD800) << 10) + (source.codeUnitAt(_offset + 1) - 0xDC00)
        : first;
    final value = String.fromCharCode(codePoint);
    _offset += hasPair ? 2 : 1;
    _codePointOffset++;
    if (value == '\n') {
      _line++;
      _column = 1;
    } else {
      _column++;
    }
    return value;
  }
  bool _isWhitespace(String value) =>
      value == ' ' || value == '\t' || value == '\r' || value == '\n';
  bool _isDigit(String value) => value.codeUnitAt(0) >= 48 && value.codeUnitAt(0) <= 57;
  bool _isLetter(String value) =>
      (value.codeUnitAt(0) >= 65 && value.codeUnitAt(0) <= 90) ||
      (value.codeUnitAt(0) >= 97 && value.codeUnitAt(0) <= 122);
  bool _isIdentifierStart(String value) => _isLetter(value) || value == '_';
  bool _isIdentifierPart(String value) =>
      _isIdentifierStart(value) || _isDigit(value);
}
