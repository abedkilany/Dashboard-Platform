part of 'm_evaluator.dart';

sealed class MRuntimeValue {
  const MRuntimeValue();
}

final class MRuntimeScalar extends MRuntimeValue {
  const MRuntimeScalar(this.kind, this.value);
  final MLiteralKind kind;
  final Object? value;
}

final class MRuntimeList extends MRuntimeValue {
  MRuntimeList(List<MRuntimeValue> values) : values = List.unmodifiable(values);
  final List<MRuntimeValue> values;
}

final class MRuntimeRecord extends MRuntimeValue {
  MRuntimeRecord(Map<String, MRuntimeValue> fields)
    : fields = Map.unmodifiable(fields);
  final Map<String, MRuntimeValue> fields;
}

final class MRuntimeTable extends MRuntimeValue {
  const MRuntimeTable(this.batch);
  final QueryBatch batch;
}

final class MRuntimePredicate extends MRuntimeValue {
  const MRuntimePredicate({
    required this.columnName,
    required this.operator,
    required this.value,
  });

  final String columnName;
  final String operator;
  final MRuntimeScalar value;
}

final class MTableOperatorCall {
  MTableOperatorCall({
    required this.function,
    required List<MRuntimeValue> arguments,
    required this.span,
  }) : arguments = List.unmodifiable(arguments);

  final String function;
  final List<MRuntimeValue> arguments;
  final MSourceSpan span;
}

/// A W3-local injection seam; concrete operator binding requires architect review.
typedef MTableOperatorResolver = EngineResult<QueryBatch> Function(
  MTableOperatorCall call,
  OperationContext context,
);

/// Validates that the bounded input belongs to the caller's current source and
/// model revision before any expression can invoke an operator.
typedef MInputBatchValidator = EngineResult<QueryBatch> Function(
  QueryBatch input,
  OperationContext context,
);

final class MExecutionResult {
  MExecutionResult._({this.batch, required this.diagnostics});

  factory MExecutionResult.success(QueryBatch batch) =>
      MExecutionResult._(batch: batch, diagnostics: const []);

  factory MExecutionResult.failure(MParseDiagnostic diagnostic) =>
      MExecutionResult._(diagnostics: [diagnostic]);

  final QueryBatch? batch;
  final List<MParseDiagnostic> diagnostics;
  bool get isSuccess => batch != null && diagnostics.isEmpty;
}

/// Evaluates bounded let/in programs through injected reviewed operators only.
