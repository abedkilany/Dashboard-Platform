import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'structured_transformation_engine.dart';

/// Optional D03 query-plan fold binding. A missing delegate returns a typed
/// unavailable failure so composition can choose the bounded local executor.
final class TransformPlanFoldingAdapter {
  const TransformPlanFoldingAdapter({required this.engine});

  // Only relational operators whose structured arguments and semantics are
  // represented by the D03 fold contract may cross the delegate boundary.
  // Operators with local error side channels, profiling, or broader advanced
  // semantics remain local until a fold mapping is explicitly reviewed.
  static const Set<String> _foldableOperators = <String>{
    'selectColumns',
    'renameColumns',
    'filterRows',
    'sortRows',
    'distinctRows',
  };

  final StructuredTransformationEngine engine;

  Future<EngineResult<QueryPlan>> foldStructured(
    TransformPlan plan,
    Map<String, SchemaSnapshot> declaredInputSchemas,
    OperationContext context,
  ) async {
    final validation = await engine.validateStructured(
      plan,
      declaredInputSchemas,
      context,
    );
    switch (validation) {
      case EngineFailed<TransformValidation>(:final failure):
        return EngineResult<QueryPlan>.failure(failure);
      case EngineSuccess<TransformValidation>():
        break;
    }
    if (plan.steps.any(
      (step) => !_foldableOperators.contains(step.operator),
    )) {
      return const EngineResult<QueryPlan>.failure(
        EngineFailure(
          code: 'transform.foldingUnsupported',
          message: 'The transformation plan is not supported for folding.',
        ),
      );
    }
    final fold = engine.foldPlan;
    if (fold == null) {
      return const EngineResult<QueryPlan>.failure(
        EngineFailure(
          code: 'transform.foldingUnavailable',
          message: 'No query-plan folding adapter is bound.',
        ),
      );
    }
    try {
      context.checkActive();
      return fold(plan, Map.unmodifiable(declaredInputSchemas), context);
    } on OperationCancelled {
      return const EngineResult<QueryPlan>.failure(
        EngineFailure(
          code: 'transform.cancelled',
          message: 'Transformation was cancelled.',
        ),
      );
    } on OperationDeadlineExceeded {
      return const EngineResult<QueryPlan>.failure(
        EngineFailure(
          code: 'transform.deadlineExceeded',
          message: 'Transformation exceeded its deadline.',
        ),
      );
    } on Object {
      return const EngineResult<QueryPlan>.failure(
        EngineFailure(
          code: 'transform.foldingFailed',
          message: 'The folding adapter could not complete the plan.',
        ),
      );
    }
  }
}
