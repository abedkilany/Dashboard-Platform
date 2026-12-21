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

    test(
      'passes only approved delimiter and group aggregate helpers to operators',
      () {
        final split = MParser().parse('''
        let Output = Table.SplitColumn(
          Source,
          "amount",
          Splitter.SplitTextByDelimiter(",", QuoteStyle.None),
          {"left", "right"}
        ) in Output
      ''');
        var splitCalled = false;
        final splitResult =
            MQueryEvaluator(
              validateInput: _approveInput,
              resolveTableCall: (call, context) {
                splitCalled = true;
                expect(call.arguments[2], isA<MRuntimeTextHelper>());
                expect(
                  (call.arguments[2] as MRuntimeTextHelper).delimiter,
                  ',',
                );
                return EngineResult<TransformErrorPageRecord>.success((
                  batch: _batch(),
                  issues: const [],
                ));
              },
            ).evaluate(
              query: split.query!,
              boundedInput: _batch(),
              context: _context(),
            );

        final grouped = MParser().parse('''
        let Output = Table.Group(
          Source,
          {"amount"},
          {{"Rows", each Table.RowCount(_), Int64.Type}, {"Total", each List.Sum([amount]), Decimal.Type}, {"Count", each List.Count([amount]), Int64.Type}}
        ) in Output
      ''');
        var groupCalled = false;
        final groupResult =
            MQueryEvaluator(
              validateInput: _approveInput,
              resolveTableCall: (call, context) {
                groupCalled = true;
                final aggregates = call.arguments[2] as MRuntimeList;
                final aggregate =
                    (aggregates.values.single as MRuntimeList).values[1]
                        as MRuntimeAggregate;
                expect(aggregate.function, 'Table.RowCount');
                expect(aggregate.columnName, isNull);
                final sumAggregate =
                    (aggregates.values.last as MRuntimeList).values[1]
                        as MRuntimeAggregate;
                expect(sumAggregate.function, 'List.Sum');
                expect(sumAggregate.columnName, 'amount');
                final countAggregate =
                    (aggregates.values.last as MRuntimeList).values[2]
                        as MRuntimeAggregate;
                expect(countAggregate.function, 'List.Count');
                expect(countAggregate.columnName, 'amount');
                return EngineResult<TransformErrorPageRecord>.success((
                  batch: _batch(),
                  issues: const [],
                ));
              },
            ).evaluate(
              query: grouped.query!,
              boundedInput: _batch(),
              context: _context(),
            );

        expect(split.isSuccess, isTrue);
        expect(splitResult.isSuccess, isTrue);
        expect(splitCalled, isTrue);
        expect(grouped.isSuccess, isTrue);
        expect(groupResult.isSuccess, isTrue);
        expect(groupCalled, isTrue);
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
