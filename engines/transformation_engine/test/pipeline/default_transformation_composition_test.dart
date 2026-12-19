import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  test('default operator composition retains the D03 folding delegate', () {
    final engine = StructuredTransformationEngine.withDefaultHandlers(
      foldPlan: _foldPlan,
    );

    expect(engine.foldPlan, same(_foldPlan));
    expect(engine.handlers.keys, contains('selectColumns'));
    expect(engine.handlers.keys, isNot(contains('profile')));
  });
}

EngineResult<QueryPlan> _foldPlan(
  TransformPlan plan,
  Map<String, SchemaSnapshot> declaredInputSchemas,
  OperationContext context,
) => const EngineResult<QueryPlan>.failure(
  EngineFailure(
    code: 'test.fold_not_invoked',
    message: 'The test only verifies composition wiring.',
  ),
);
