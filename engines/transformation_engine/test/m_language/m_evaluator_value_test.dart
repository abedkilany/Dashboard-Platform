import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_evaluator.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('MQueryEvaluator value semantics', () {
    test(
      'evaluates typed literals and combines table references in bounded calls',
      () {
        final parsed = MParser().parse('''
        let
          Typed = Table.TransformColumnTypes(Source, {{"amount", Decimal.Type}}),
          Replaced = Table.ReplaceValue(Typed, "old", "new", Replacer.ReplaceValue, {"amount"}),
          Combined = Table.Combine({Replaced, Replaced})
        in Combined
      ''');
        final calledFunctions = <String>[];
        final result =
            MQueryEvaluator(
              validateInput: _approveInput,
              resolveTableCall: (call, context) {
                calledFunctions.add(call.function);
                if (call.function == 'Combine') {
                  expect(call.arguments.first, isA<MRuntimeList>());
                }
                return EngineResult<TransformErrorPageRecord>.success((
                  batch: _batch(),
                  issues: const [],
                ));
              },
            ).evaluate(
              query: parsed.query!,
              boundedInput: _batch(),
              context: _context(),
            );

        expect(parsed.isSuccess, isTrue);
        expect(result.isSuccess, isTrue);
        expect(calledFunctions, [
          'TransformColumnTypes',
          'ReplaceValue',
          'Combine',
        ]);
      },
    );
  });
}

EngineResult<QueryBatch> _approveInput(
  QueryBatch input,
  OperationContext context,
) => EngineResult<QueryBatch>.success(input);

OperationContext _context({int maxRows = 10}) => OperationContext(
  correlationId: 'request-1',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(seconds: 10)),
  budget: ExecutionBudget(
    maxRows: maxRows,
    maxBytes: 4096,
    timeout: const Duration(seconds: 10),
    maxConcurrency: 1,
  ),
);

QueryBatch _batch() => QueryBatch(
  columns: const [
    QueryColumn(
      id: 'col-id',
      name: 'amount',
      logicalType: 'integer',
      nullable: false,
    ),
  ],
  rows: const [
    [IntegerValue(4)],
  ],
  partial: false,
);
