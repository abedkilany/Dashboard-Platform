import 'dart:convert';

import 'm_syntax.dart';
import 'm_token.dart';
part 'm_tokenizer_scan.dart';

/// A bounded scanner. It has no filesystem, network, or evaluation hooks.
final class MTokenizer extends _MTokenizerState with _MTokenizerScanner {
  MTokenizer(
    super.source, {
    super.maxSourceBytes = 262144,
    super.maxTokens = 16384,
    super.maxTextBytes = 65536,
  });
}

abstract class _MTokenizerState {
  _MTokenizerState(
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

  Never _fail(
    String code,
    String message,
    int offset, [
    int? line,
    int? column,
  ]) {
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
  String _peekNext() =>
      _offset + 1 < source.length ? source[_offset + 1] : '\u0000';

  String _advance() {
    final first = source.codeUnitAt(_offset);
    final hasPair =
        first >= 0xD800 &&
        first <= 0xDBFF &&
        _offset + 1 < source.length &&
        source.codeUnitAt(_offset + 1) >= 0xDC00 &&
        source.codeUnitAt(_offset + 1) <= 0xDFFF;
    final codePoint = hasPair
        ? 0x10000 +
              ((first - 0xD800) << 10) +
              (source.codeUnitAt(_offset + 1) - 0xDC00)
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
  bool _isDigit(String value) =>
      value.codeUnitAt(0) >= 48 && value.codeUnitAt(0) <= 57;
  bool _isLetter(String value) =>
      (value.codeUnitAt(0) >= 65 && value.codeUnitAt(0) <= 90) ||
      (value.codeUnitAt(0) >= 97 && value.codeUnitAt(0) <= 122);
  bool _isIdentifierStart(String value) => _isLetter(value) || value == '_';
  bool _isIdentifierPart(String value) =>
      _isIdentifierStart(value) || _isDigit(value);
}
