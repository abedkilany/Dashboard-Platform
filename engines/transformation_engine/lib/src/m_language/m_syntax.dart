/// Source location uses zero-based Unicode code-point offsets and one-based line/column.
final class MSourceSpan {
  const MSourceSpan({
    required this.startOffset,
    required this.endOffset,
    required this.line,
    required this.column,
  });

  final int startOffset;
  final int endOffset;
  final int line;
  final int column;
}

final class MParseDiagnostic {
  const MParseDiagnostic({
    required this.code,
    required this.message,
    required this.span,
  });

  final String code;
  final String message;
  final MSourceSpan span;
}

final class MParseResult {
  const MParseResult._({this.query, required this.diagnostics});

  factory MParseResult.success(MQuery query) =>
      MParseResult._(query: query, diagnostics: const []);

  factory MParseResult.failure(List<MParseDiagnostic> diagnostics) =>
      MParseResult._(diagnostics: List.unmodifiable(diagnostics));

  final MQuery? query;
  final List<MParseDiagnostic> diagnostics;
  bool get isSuccess => query != null && diagnostics.isEmpty;
}

final class MQuery {
  MQuery({required List<MLetBinding> bindings, required this.result})
    : bindings = List.unmodifiable(bindings);

  final List<MLetBinding> bindings;
  final MExpression result;
}

final class MLetBinding {
  const MLetBinding({
    required this.name,
    required this.value,
    required this.span,
  });

  final String name;
  final MExpression value;
  final MSourceSpan span;
}

sealed class MExpression {
  const MExpression({required this.span});
  final MSourceSpan span;
}

final class MLiteral extends MExpression {
  const MLiteral({
    required super.span,
    required this.value,
    required this.kind,
  });

  /// Decimal numbers stay as their original lexeme; no binary float is made.
  final Object? value;
  final MLiteralKind kind;
}

enum MLiteralKind { nullValue, boolean, number, text, date, datetime }

final class MIdentifier extends MExpression {
  const MIdentifier({required super.span, required this.name});
  final String name;
}

final class MList extends MExpression {
  MList({required super.span, required List<MExpression> values})
    : values = List.unmodifiable(values);
  final List<MExpression> values;
}

final class MRecordField {
  const MRecordField({
    required this.name,
    required this.value,
    required this.span,
  });
  final String name;
  final MExpression value;
  final MSourceSpan span;
}

final class MRecord extends MExpression {
  MRecord({required super.span, required List<MRecordField> fields})
    : fields = List.unmodifiable(fields);
  final List<MRecordField> fields;
}

final class MFieldReference extends MExpression {
  const MFieldReference({required super.span, required this.name});
  final String name;
}

final class MTableCall extends MExpression {
  MTableCall({
    required super.span,
    required this.function,
    required List<MExpression> args,
  }) : args = List.unmodifiable(args);
  final String function;
  final List<MExpression> args;
}

final class MFunctionCall extends MExpression {
  MFunctionCall({
    required super.span,
    required this.function,
    required List<MExpression> args,
  }) : args = List.unmodifiable(args);

  final String function;
  final List<MExpression> args;
}

final class MEach extends MExpression {
  const MEach({required super.span, required this.body});
  final MExpression body;
}

final class MBinary extends MExpression {
  const MBinary({
    required super.span,
    required this.operator,
    required this.left,
    required this.right,
  });
  final String operator;
  final MExpression left;
  final MExpression right;
}

final class MUnary extends MExpression {
  const MUnary({
    required super.span,
    required this.operator,
    required this.operand,
  });
  final String operator;
  final MExpression operand;
}

/// Calendar components are preserved until schema-aware type binding.
final class MTemporalValue {
  MTemporalValue(List<int> parts) : parts = List.unmodifiable(parts);
  final List<int> parts;
}
