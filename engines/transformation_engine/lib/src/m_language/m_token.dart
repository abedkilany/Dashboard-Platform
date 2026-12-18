import 'm_syntax.dart';

enum MTokenKind { identifier, number, text, symbol, end }

final class MToken {
  const MToken({
    required this.kind,
    required this.lexeme,
    required this.offset,
    required this.endOffset,
    required this.line,
    required this.column,
  });

  final MTokenKind kind;
  final String lexeme;
  final int offset;
  final int endOffset;
  final int line;
  final int column;

  MSourceSpan get span => MSourceSpan(
    startOffset: offset,
    endOffset: endOffset,
    line: line,
    column: column,
  );
}

final class MTokenizationException implements Exception {
  const MTokenizationException(this.diagnostic);
  final MParseDiagnostic diagnostic;
}
