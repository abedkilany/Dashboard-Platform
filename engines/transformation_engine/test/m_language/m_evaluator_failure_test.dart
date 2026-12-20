import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_evaluator.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_syntax.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('MQueryEvaluator failure boundaries', () {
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

    test(
      'preflights unsupported syntax before any earlier operator side effect',
      () {
        const callSpan = MSourceSpan(
          startOffset: 10,
          endOffset: 50,
          line: 1,
          column: 11,
        );
        const unsupportedSpan = MSourceSpan(
          startOffset: 60,
          endOffset: 66,
          line: 2,
          column: 3,
        );
        final query = MQuery(
          bindings: [
            MLetBinding(
              name: 'Selected',
              span: callSpan,
              value: MTableCall(
                span: callSpan,
                function: 'SelectColumns',
                args: [
                  const MIdentifier(span: callSpan, name: 'Source'),
                  MList(
                    span: callSpan,
                    values: [
                      const MLiteral(
                        span: callSpan,
                        kind: MLiteralKind.text,
                        value: 'col-id',
                      ),
                    ],
                  ),
                ],
              ),
            ),
            MLetBinding(
              name: 'Unsupported',
              span: unsupportedSpan,
              value: MUnary(
                span: unsupportedSpan,
                operator: '+',
                operand: const MLiteral(
                  span: unsupportedSpan,
                  kind: MLiteralKind.number,
                  value: '1',
                ),
              ),
            ),
          ],
          result: const MIdentifier(span: callSpan, name: 'Selected'),
        );
        var operatorCalled = false;
        final result = MQueryEvaluator(
          validateInput: _approveInput,
          resolveTableCall: (call, context) {
            operatorCalled = true;
            return EngineResult<TransformErrorPageRecord>.success((
              batch: _batch(),
              issues: const [],
            ));
          },
        ).evaluate(query: query, boundedInput: _batch(), context: _context());

        expect(operatorCalled, isFalse);
        expect(result.diagnostics.single.code, 'runtime.expressionUnsupported');
        expect(result.diagnostics.single.span.startOffset, 60);
        expect(result.diagnostics.single.span.line, 2);
        expect(result.diagnostics.single.span.column, 3);
      },
    );

    test('keeps Table.Profile on its typed result port without invoking a table resolver', () {
      const source = 'let Stats = Table.Profile(Source) in Stats';
      final parsed = MParser().parse(source);
      var operatorCalled = false;
      final result =
          MQueryEvaluator(
            validateInput: _approveInput,
            resolveTableCall: (call, context) {
              operatorCalled = true;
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

      expect(operatorCalled, isFalse);
      expect(
        result.diagnostics.single.code,
        'runtime.qualityReportPortRequired',
      );
      expect(
        result.diagnostics.single.span.startOffset,
        source.indexOf('Table.Profile'),
      );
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
