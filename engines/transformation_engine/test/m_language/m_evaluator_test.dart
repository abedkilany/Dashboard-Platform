// Authored Part A source tests; NOT RUN.
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_evaluator.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('MQueryEvaluator', () {
    test(
      'evaluates let aliases and delegates to the injected table operator',
      () {
        final parsed = MParser().parse(
          'let InputStep = Source, OutputStep = Table.SelectColumns(InputStep, {"col-id"}) in OutputStep',
        );
        final input = _batch();
        var called = false;
        final evaluator = MQueryEvaluator(
          validateInput: _approveInput,
          resolveTableCall: (call, context) {
            called = true;
            expect(context.requestId, 'request-1');
            expect(call.function, 'SelectColumns');
            expect(call.arguments.first, isA<MRuntimeTable>());
            final columns = call.arguments[1] as MRuntimeList;
            expect((columns.values.single as MRuntimeScalar).value, 'col-id');
            return EngineResult<TransformErrorPageRecord>.success((
              batch: input,
              issues: const [],
            ));
          },
        );

        final result = evaluator.evaluate(
          query: parsed.query!,
          boundedInput: input,
          context: _context(),
        );

        expect(parsed.isSuccess, isTrue);
        expect(called, isTrue);
        expect(result.isSuccess, isTrue);
        expect(result.batch, same(input));
      },
    );

    test('rejects unresolved null predicates before invoking an operator', () {
      final parsed = MParser().parse(
        'let Filtered = Table.SelectRows(Source, each [amount] = null) in Filtered',
      );
      var called = false;
      final result =
          MQueryEvaluator(
            validateInput: _approveInput,
            resolveTableCall: (call, context) {
              called = true;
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
      expect(called, isFalse);
      expect(result.diagnostics.single.code, 'runtime.nullPredicateUnresolved');
    });

    test('propagates safe operator diagnostics without a partial batch', () {
      final parsed = MParser().parse(
        'let OutputStep = Table.SelectColumns(Source, {"missing"}) in OutputStep',
      );
      final result =
          MQueryEvaluator(
            validateInput: _approveInput,
            resolveTableCall: (call, context) =>
                EngineResult<TransformErrorPageRecord>.failure(
                  const EngineFailure(
                    code: 'unknown_column',
                    message: 'Column is not available.',
                  ),
                ),
          ).evaluate(
            query: parsed.query!,
            boundedInput: _batch(),
            context: _context(),
          );

      expect(result.isSuccess, isFalse);
      expect(result.batch, isNull);
      expect(result.diagnostics.single.code, 'unknown_column');
      expect(result.diagnostics.single.span.startOffset, greaterThan(0));
    });

    test('rejects over-budget input before operator execution', () {
      final parsed = MParser().parse(
        'let OutputStep = Table.SelectColumns(Source, {"col-id"}) in OutputStep',
      );
      var called = false;
      final result =
          MQueryEvaluator(
            validateInput: _approveInput,
            resolveTableCall: (call, context) {
              called = true;
              return EngineResult<TransformErrorPageRecord>.success((
                batch: _batch(),
                issues: const [],
              ));
            },
          ).evaluate(
            query: parsed.query!,
            boundedInput: _batch(),
            context: _context(maxRows: 0),
          );

      expect(called, isFalse);
      expect(result.diagnostics.single.code, 'runtime.budgetRequired');
    });

    test('rejects an unapproved or stale input before operator execution', () {
      final parsed = MParser().parse(
        'let OutputStep = Table.SelectColumns(Source, {"col-id"}) in OutputStep',
      );
      var called = false;
      final result =
          MQueryEvaluator(
            validateInput: (input, context) => EngineResult<QueryBatch>.failure(
              const EngineFailure(
                code: 'stale_input',
                message: 'Input revision is stale.',
              ),
            ),
            resolveTableCall: (call, context) {
              called = true;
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

      expect(called, isFalse);
      expect(result.diagnostics.single.code, 'stale_input');
    });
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
