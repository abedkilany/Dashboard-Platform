// Authored Part A sources only; do not execute until Part B is authorized.
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:dashboard_transformation_engine/src/pipeline/error_aware_transformation_adapter.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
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

    test('persisted evaluation rejects a stale revision before execution', () async {
      final repository = _FixedPipelineRepository(
        StoredTransformPipeline(
          projectId: 'project',
          pipelineId: 'pipeline',
          plan: _singleSelectPlan(),
          projectRevision: 4,
        ),
      );
      final results = await _identityEngine()
          .evaluatePersistedWithErrors(
            repository: repository,
            pipelineId: 'pipeline',
            expectedRevision: 1,
            declaredInputs: {
              'Source': TransformErrorPage(
                batch: _textBatch('safe'),
                issues: const [],
              ),
            },
            context: _context(projectId: 'project'),
          )
          .toList();

      expect(results.single, isA<EngineFailed<TransformErrorPage>>());
      expect(
        (results.single as EngineFailed<TransformErrorPage>).failure.code,
        'transform.pipelineStale',
      );
      expect(repository.loadCount, 1);
    });

    test('persisted evaluation uses the repository plan and exact identity', () async {
      final repository = _FixedPipelineRepository(
        StoredTransformPipeline(
          projectId: 'project',
          pipelineId: 'pipeline',
          plan: _singleSelectPlan(),
          projectRevision: 4,
        ),
      );
      final results = await _identityEngine()
          .evaluatePersistedWithErrors(
            repository: repository,
            pipelineId: 'pipeline',
            expectedRevision: 0,
            declaredInputs: {
              'Source': TransformErrorPage(
                batch: _textBatch('safe'),
                issues: const [],
              ),
            },
            context: _context(projectId: 'project'),
          )
          .toList();

      expect(results.single, isA<EngineSuccess<TransformErrorPage>>());
      expect(repository.loadCount, 1);
    });

    test('persisted evaluation rejects invalid identity before repository access', () async {
      final repository = _FixedPipelineRepository(
        StoredTransformPipeline(
          projectId: 'project',
          pipelineId: 'pipeline',
          plan: _singleSelectPlan(),
          projectRevision: 4,
        ),
      );
      final results = await _identityEngine()
          .evaluatePersistedWithErrors(
            repository: repository,
            pipelineId: '',
            expectedRevision: 0,
            declaredInputs: const {},
            context: _context(projectId: 'project'),
          )
          .toList();

      expect(
        (results.single as EngineFailed<TransformErrorPage>).failure.code,
        'transform.pipelineIdentityInvalid',
      );
      expect(repository.loadCount, 0);
    });

    test('persisted evaluation rejects a different project identity', () async {
      final repository = _FixedPipelineRepository(
        StoredTransformPipeline(
          projectId: 'other-project',
          pipelineId: 'pipeline',
          plan: _singleSelectPlan(),
          projectRevision: 4,
        ),
      );
      final results = await _identityEngine()
          .evaluatePersistedWithErrors(
            repository: repository,
            pipelineId: 'pipeline',
            expectedRevision: 0,
            declaredInputs: const {},
            context: _context(projectId: 'project'),
          )
          .toList();

      expect(
        (results.single as EngineFailed<TransformErrorPage>).failure.code,
        'transform.pipelineStale',
      );
      expect(repository.loadCount, 1);
    });

    test('persisted evaluation reports cancellation and deadline distinctly', () async {
      final repository = _FixedPipelineRepository(
        StoredTransformPipeline(
          projectId: 'project',
          pipelineId: 'pipeline',
          plan: _singleSelectPlan(),
          projectRevision: 4,
        ),
      );
      final engine = _identityEngine();
      final cancelled = await engine
          .evaluatePersistedWithErrors(
            repository: repository,
            pipelineId: 'pipeline',
            expectedRevision: 0,
            declaredInputs: const {},
            context: _context(
              projectId: 'project',
              cancellation: CancellationToken()..cancel(),
            ),
          )
          .toList();
      final expired = await engine
          .evaluatePersistedWithErrors(
            repository: repository,
            pipelineId: 'pipeline',
            expectedRevision: 0,
            declaredInputs: const {},
            context: _context(projectId: 'project', expired: true),
          )
          .toList();

      expect(
        (cancelled.single as EngineFailed<TransformErrorPage>).failure.code,
        'transform.cancelled',
      );
      expect(
        (expired.single as EngineFailed<TransformErrorPage>).failure.code,
        'transform.deadlineExceeded',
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

OperationContext _context({
  int maxBytes = 1024 * 1024,
  String? projectId,
  CancellationToken? cancellation,
  bool expired = false,
}) => OperationContext(
  correlationId: 'pipeline-guardrail-test',
  projectId: projectId,
  cancellation: cancellation ?? CancellationToken(),
  deadline: expired ? DateTime.utc(2000) : DateTime.utc(2030),
  modelRevision: 0,
  budget: ExecutionBudget(
    maxRows: 100,
    maxBytes: maxBytes,
    timeout: const Duration(seconds: 20),
    maxConcurrency: 1,
  ),
);

final class _FixedPipelineRepository implements TransformPipelineRepositoryPort {
  _FixedPipelineRepository(this.pipeline);

  final StoredTransformPipeline pipeline;
  int loadCount = 0;

  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  ) async {
    loadCount++;
    return EngineResult<StoredTransformPipeline>.success(pipeline);
  }

  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) async => EngineResult<StoredTransformPipeline>.failure(
    const EngineFailure(
      code: 'test.repositoryReadOnly',
      message: 'Test repository is read only.',
    ),
  );
}
