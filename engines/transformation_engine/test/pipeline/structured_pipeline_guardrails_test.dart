// Authored Part A sources only; do not execute until Part B is authorized.
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:dashboard_transformation_engine/src/pipeline/error_aware_transformation_adapter.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:dashboard_transformation_engine/src/pipeline/transform_plan_folding_adapter.dart';
import 'package:test/test.dart';

void main() {
  group('StructuredTransformationEngine guardrails', () {
    test('error-aware adapter preserves masked issues', () async {
      final engine = StructuredTransformationEngine(
        handlers: {
          'selectColumns': (step, inputs, context) =>
              EngineResult<TransformErrorPageRecord>.success(inputs.single),
        },
      );
      final input = ErrorAwareResultPage(
        maskedBatch: _maskedTextBatch(),
        issues: const [
          ResultCellIssue(
            rowIndex: 0,
            columnId: 'amount',
            code: 'conversion.invalid',
          ),
        ],
      );
      final adapter = ErrorAwareTransformationAdapter(engine: engine);

      final results = await adapter
          .evaluateErrorAware(
            _singleSelectPlan(),
            {'Source': input},
            _context(),
          )
          .toList();

      final result = results.single as EngineSuccess<ErrorAwareResultPage>;
      expect(result.value.hasErrors, isTrue);
      expect(result.value.issues.single.code, 'conversion.invalid');
      expect(
        result.value.maskedBatchForErrorAwareProcessing.rows.single.single,
        isA<NullValue>(),
      );
    });

    test('rejects peak input plus output memory over the operation budget', () async {
      final engine = _identityEngine();
      final results = await engine
          .evaluateStructuredWithErrors(
            _singleSelectPlan(),
            {
              'Source': TransformErrorPage(
                batch: _textBatch('x' * 300),
                issues: const [],
              ),
            },
            _context(maxBytes: 512),
          )
          .toList();

      expect(results.single, isA<EngineFailed<TransformErrorPage>>());
      expect(
        (results.single as EngineFailed<TransformErrorPage>).failure.code,
        'transform.retainedBudgetExceeded',
      );
    });

    test('releases dead intermediate pages while retaining the final page', () async {
      final results = await _identityEngine()
          .evaluateStructuredWithErrors(
            _pipelineWithThreeSequentialSteps(),
            {
              'Source': TransformErrorPage(
                batch: _textBatch('x' * 180),
                issues: const [],
              ),
            },
            _context(maxBytes: 500),
          )
          .toList();

      expect(results.single, isA<EngineSuccess<TransformErrorPage>>());
    });

    test('default composition registers page-producing basic and advanced handlers', () {
      final engine = StructuredTransformationEngine.withDefaultHandlers();

      expect(engine.handlers, contains('selectColumns'));
      expect(engine.handlers, contains('splitColumn'));
      expect(engine.handlers, isNot(contains('profile')));
    });

    test('folding adapter returns unavailable without a D03 binding', () async {
      final adapter = TransformPlanFoldingAdapter(
        engine: StructuredTransformationEngine(handlers: const {}),
      );
      final result = await adapter.foldStructured(
        _singleSelectPlan(),
        {
          'Source': SchemaSnapshot(
            sourceId: 'source',
            databaseId: 'database',
            tables: const [],
            columns: const [],
            keys: const [],
            revision: 1,
            fingerprint: 'schema-v1',
          ),
        },
        _context(),
      );

      expect(result, isA<EngineFailed<QueryPlan>>());
      expect(
        (result as EngineFailed<QueryPlan>).failure.code,
        'transform.foldingUnavailable',
      );
    });

    test('codec rejects references to undeclared source inputs', () {
      expect(
        () => TransformPlanV2Codec.decodeObject({
          'schemaVersion': 2,
          'revision': 0,
          'declaredInputs': ['Source'],
          'steps': [
            {
              'id': 'first',
              'operator': 'selectColumns',
              'structuredArgs': {},
              'inputRefs': [
                {'kind': 'source', 'id': 'Missing'},
              ],
            },
          ],
        }),
        throwsA(isA<TransformProtocolException>()),
      );
    });
  });
}

StructuredTransformationEngine _identityEngine() =>
    StructuredTransformationEngine(
      handlers: {
        'selectColumns': (step, inputs, context) =>
            EngineResult<TransformErrorPageRecord>.success(inputs.single),
      },
    );

TransformPlan _singleSelectPlan() => TransformPlan(
  schemaVersion: 2,
  revision: 0,
  declaredInputs: const ['Source'],
  steps: [
    TransformStep.structured(
      id: 'selected',
      operator: 'selectColumns',
      structuredArgs: {
        'columnIds': ListTransformArgument([
          const ScalarTransformArgument(TextValue('amount')),
        ]),
      },
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.source, id: 'Source'),
      ],
    ),
  ],
);

TransformPlan _pipelineWithThreeSequentialSteps() {
  TransformInputRef input(String id) => TransformInputRef(
    kind: id == 'Source' ? TransformInputKind.source : TransformInputKind.step,
    id: id,
  );
  TransformStep step(String id, String source) => TransformStep.structured(
    id: id,
    operator: 'selectColumns',
    structuredArgs: {
      'columnIds': ListTransformArgument([
        const ScalarTransformArgument(TextValue('amount')),
      ]),
    },
    inputRefs: [input(source)],
  );
  return TransformPlan(
    schemaVersion: 2,
    revision: 0,
    declaredInputs: const ['Source'],
    steps: [
      step('one', 'Source'),
      step('two', 'one'),
      step('three', 'two'),
    ],
  );
}

QueryBatch _textBatch(String value) => QueryBatch(
  columns: const [
    QueryColumn(
      id: 'amount',
      name: 'Amount',
      logicalType: 'text',
      nullable: true,
    ),
  ],
  rows: <List<TypedValue>>[
    [TextValue(value)],
  ],
);

QueryBatch _maskedTextBatch() => QueryBatch(
  columns: const [
    QueryColumn(
      id: 'amount',
      name: 'Amount',
      logicalType: 'text',
      nullable: true,
    ),
  ],
  rows: const <List<TypedValue>>[
    [NullValue()],
  ],
);

OperationContext _context({int maxBytes = 1024 * 1024}) => OperationContext(
  correlationId: 'pipeline-guardrail-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  modelRevision: 0,
  budget: ExecutionBudget(
    maxRows: 100,
    maxBytes: maxBytes,
    timeout: const Duration(seconds: 20),
    maxConcurrency: 1,
  ),
);
