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
  const MRuntimeTable(this.page);
  final TransformErrorPage page;
  QueryBatch get batch => page.batch;
}

final class MRuntimeAggregate extends MRuntimeValue {
  const MRuntimeAggregate({required this.function, this.columnName});

  final String function;
  final String? columnName;
}

final class MRuntimeTextHelper extends MRuntimeValue {
  const MRuntimeTextHelper({required this.function, required this.delimiter});

  final String function;
  final String delimiter;
}

sealed class MRuntimePredicate extends MRuntimeValue {
  const MRuntimePredicate();
}

final class MRuntimePredicateLeaf extends MRuntimePredicate {
  const MRuntimePredicateLeaf({
    required this.columnName,
    required this.operator,
    this.value,
  });

  final String columnName;
  final String operator;
  final MRuntimeScalar? value;
}

final class MRuntimePredicateAnd extends MRuntimePredicate {
  MRuntimePredicateAnd(List<MRuntimePredicate> args)
    : args = List<MRuntimePredicate>.unmodifiable(args);
  final List<MRuntimePredicate> args;
}

final class MRuntimePredicateOr extends MRuntimePredicate {
  MRuntimePredicateOr(List<MRuntimePredicate> args)
    : args = List<MRuntimePredicate>.unmodifiable(args);
  final List<MRuntimePredicate> args;
}

final class MRuntimePredicateNot extends MRuntimePredicate {
  const MRuntimePredicateNot(this.arg);
  final MRuntimePredicate arg;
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
typedef MTableOperatorResolver =
    EngineResult<TransformErrorPageRecord> Function(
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
  MExecutionResult._({
    this.page,
    this.qualityReport,
    required this.diagnostics,
  });

  factory MExecutionResult.success(TransformErrorPage page) =>
      MExecutionResult._(page: page, diagnostics: const []);

  factory MExecutionResult.qualityReportSuccess(QualityReportResult report) =>
      MExecutionResult._(qualityReport: report, diagnostics: const []);

  factory MExecutionResult.failure(MParseDiagnostic diagnostic) =>
      MExecutionResult._(diagnostics: [diagnostic]);

  final TransformErrorPage? page;
  final QualityReportResult? qualityReport;
  bool get isQualityReportSuccess =>
      qualityReport != null && page == null && diagnostics.isEmpty;
  QueryBatch? get batch => page?.batch;
  List<TransformCellIssue> get issues => page?.issues ?? const [];
  final List<MParseDiagnostic> diagnostics;
  MParseDiagnostic? get diagnostic =>
      diagnostics.isEmpty ? null : diagnostics.first;
  bool get isSuccess =>
      diagnostics.isEmpty && (batch != null || qualityReport != null);
}

/// Evaluates bounded let/in programs through injected reviewed operators only.
