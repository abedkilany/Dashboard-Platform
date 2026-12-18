// Authored Part A source tests; do not execute until Part B is authorized.
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:dashboard_transformation_engine/src/pipeline/project_pipeline_repository.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  group('TransformPlanV2Codec', () {
    test('round trips ordered nested arguments and source/step references', () {
      final plan = _plan();
      final encoded = TransformPlanV2Codec.encode(plan);
      final decoded = TransformPlanV2Codec.decode(encoded);

      expect(TransformPlanV2Codec.encode(decoded), encoded);
      expect(decoded.schemaVersion, 2);
      expect(
        decoded.steps.first.inputRefs.single.kind,
        TransformInputKind.source,
      );
      expect(decoded.steps.last.inputRefs.single.kind, TransformInputKind.step);
      expect(
        decoded.steps.first.structuredArgs['predicate'],
        isA<RecordTransformArgument>(),
      );
    });

    test(
      'rejects duplicate keys, unknown tags, V1 payloads and binary values',
      () {
        expect(
          () => TransformPlanV2Codec.decode(
            '{"schemaVersion":2,"schemaVersion":2,"revision":0,"declaredInputs":[],"steps":[]}',
          ),
          throwsA(isA<TransformProtocolException>()),
        );
        expect(
          () => TransformPlanV2Codec.decode(
            '{"schemaVersion":3,"revision":0,"declaredInputs":[],"steps":[]}',
          ),
          throwsA(isA<TransformProtocolException>()),
        );
        expect(
          () => TransformPlanV2Codec.encode(
            TransformPlan(
              schemaVersion: 2,
              revision: 0,
              declaredInputs: const ['Source'],
              steps: [
                TransformStep.structured(
                  id: 'bad',
                  operator: 'profile',
                  structuredArgs: {
                    'columnIds': ListTransformArgument([
                      const ScalarTransformArgument(TextValue('column')),
                    ]),
                    'unexpected': ScalarTransformArgument(BinaryValue([1])),
                  },
                  inputRefs: const [
                    TransformInputRef(
                      kind: TransformInputKind.source,
                      id: 'Source',
                    ),
                  ],
                ),
              ],
            ),
          ),
          throwsA(isA<TransformProtocolException>()),
        );
      },
    );

    test('rejects malformed references and noncanonical decimal values', () {
      expect(
        () => TransformPlan(
          schemaVersion: 2,
          revision: 0,
          declaredInputs: const ['Source'],
          steps: [
            TransformStep.structured(
              id: 'first',
              operator: 'selectColumns',
              structuredArgs: {
                'columnIds': ListTransformArgument([
                  const ScalarTransformArgument(TextValue('column')),
                ]),
              },
              inputRefs: const [
                TransformInputRef(kind: TransformInputKind.step, id: 'later'),
              ],
            ),
            TransformStep.structured(
              id: 'later',
              operator: 'selectColumns',
              structuredArgs: {
                'columnIds': ListTransformArgument([
                  const ScalarTransformArgument(TextValue('column')),
                ]),
              },
              inputRefs: const [
                TransformInputRef(
                  kind: TransformInputKind.source,
                  id: 'Source',
                ),
              ],
            ),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => TransformPlanV2Codec.decode(
          '{"schemaVersion":2,"revision":0,"declaredInputs":["Source"],"steps":[{"id":"step","operator":"replaceValue","structuredArgs":{"columnId":{"kind":"scalar","value":{"kind":"text","value":"c"}},"match":{"kind":"scalar","value":{"kind":"decimal","value":"01.2"}},"replacement":{"kind":"scalar","value":{"kind":"decimal","value":"2"}},"textComparison":{"kind":"scalar","value":{"kind":"text","value":"ordinal"}}},"inputRefs":[{"kind":"source","id":"Source"}]}]}',
        ),
        throwsA(isA<TransformProtocolException>()),
      );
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

  group('TransformErrorPage', () {
    test('accepts a masked error cell with one safe issue', () {
      final page = TransformErrorPage(
        batch: _batch(const NullValue()),
        issues: const [
          TransformCellIssue(
            rowIndex: 0,
            columnId: 'amount',
            code: 'conversion.invalid',
          ),
        ],
      );

      expect(page.issues, hasLength(1));
      expect(page.toRecord().issues.single.columnId, 'amount');
    });

    test('rejects unmasked, duplicate, out-of-range and unsafe issues', () {
      TransformErrorPage build({
        required QueryBatch batch,
        required List<TransformCellIssue> issues,
      }) => TransformErrorPage(batch: batch, issues: issues);

      expect(
        () => build(
          batch: _batch(const IntegerValue(4)),
          issues: const [
            TransformCellIssue(
              rowIndex: 0,
              columnId: 'amount',
              code: 'conversion.invalid',
            ),
          ],
        ),
        throwsA(isA<TransformProtocolException>()),
      );
      expect(
        () => build(
          batch: _batch(const NullValue()),
          issues: const [
            TransformCellIssue(
              rowIndex: 0,
              columnId: 'amount',
              code: 'conversion.invalid',
            ),
            TransformCellIssue(
              rowIndex: 0,
              columnId: 'amount',
              code: 'operator.error',
            ),
          ],
        ),
        throwsA(isA<TransformProtocolException>()),
      );
      expect(
        () => build(
          batch: _batch(const NullValue()),
          issues: const [
            TransformCellIssue(
              rowIndex: 1,
              columnId: 'amount',
              code: 'conversion.invalid',
            ),
          ],
        ),
        throwsA(isA<TransformProtocolException>()),
      );
      expect(
        () => build(
          batch: _batch(const NullValue()),
          issues: const [
            TransformCellIssue(
              rowIndex: 0,
              columnId: 'amount',
              code: 'password=secret',
            ),
          ],
        ),
        throwsA(isA<TransformProtocolException>()),
      );
    });
  });

  group('ProjectTransformPipelineRepository', () {
    test('uses project CAS and reloads the exact saved V2 plan', () async {
      final storage = _MemoryStorage();
      final repository = ProjectTransformPipelineRepository(storage: storage);
      final context = _context(projectId: 'project-1');

      final created = await repository.savePipeline(
        'pipeline-1',
        _plan(),
        null,
        0,
        context,
      );
      expect(created, isA<EngineSuccess<StoredTransformPipeline>>());
      final loaded = await repository.loadPipeline('pipeline-1', context);
      expect(loaded, isA<EngineSuccess<StoredTransformPipeline>>());
      final value = (loaded as EngineSuccess<StoredTransformPipeline>).value;
      expect(
        TransformPlanV2Codec.encode(value.plan),
        TransformPlanV2Codec.encode(_plan()),
      );
      expect(value.projectRevision, 1);
    });

    test(
      'rejects stale project revisions and create over an existing ID',
      () async {
        final repository = ProjectTransformPipelineRepository(
          storage: _MemoryStorage(),
        );
        final context = _context(projectId: 'project-1');
        await repository.savePipeline('pipeline-1', _plan(), null, 0, context);

        final stale = await repository.savePipeline(
          'pipeline-2',
          _plan(),
          null,
          0,
          context,
        );
        final duplicate = await repository.savePipeline(
          'pipeline-1',
          _plan(),
          null,
          1,
          context,
        );
        expect(stale, isA<EngineFailed<StoredTransformPipeline>>());
        expect(duplicate, isA<EngineFailed<StoredTransformPipeline>>());
      },
    );

    test('does not persist legacy scalar plans', () async {
      final repository = ProjectTransformPipelineRepository(
        storage: _MemoryStorage(),
      );
      final legacy = TransformPlan(
        revision: 0,
        steps: [
          TransformStep(id: 'legacy', operator: 'select', args: const {}),
        ],
      );

      final result = await repository.savePipeline(
        'pipeline-1',
        legacy,
        null,
        0,
        _context(projectId: 'project-1'),
      );
      expect(result, isA<EngineFailed<StoredTransformPipeline>>());
    });
  });

  group('StructuredTransformationEngine', () {
    test('fails closed when a versioned operator has no binding', () async {
      final engine = StructuredTransformationEngine(handlers: const {});
      final results = await engine.evaluateStructured(_plan(), {
        'Source': _batch(const IntegerValue(1)),
      }, _context()).toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryBatch>>());
    });

    test('preserves incomplete input in the error-aware result', () async {
      final engine = StructuredTransformationEngine(
        handlers: {
          'selectColumns': (step, inputs, context) =>
              EngineResult<TransformErrorPageRecord>.success(inputs.single),
        },
      );
      final plan = TransformPlan(
        schemaVersion: 2,
        revision: 0,
        declaredInputs: const ['Source'],
        steps: [
          TransformStep.structured(
            id: 'step',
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
      final results = await engine.evaluateStructuredWithErrors(plan, {
        'Source': TransformErrorPage(
          batch: _batch(const IntegerValue(1), partial: true),
          issues: const [],
        ),
      }, _context()).toList();

      final result = results.single as EngineSuccess<TransformErrorPage>;
      expect(result.value.batch.partial, isTrue);
    });

    test('ErrorAwareTransformationPort preserves masked issues', () async {
      final engine = StructuredTransformationEngine(
        handlers: {
          'selectColumns': (step, inputs, context) =>
              EngineResult<TransformErrorPageRecord>.success(inputs.single),
        },
      );
      final input = ErrorAwareResultPage(
        maskedBatch: _batch(const NullValue()),
        issues: const [
          ResultCellIssue(
            rowIndex: 0,
            columnId: 'amount',
            code: 'conversion.invalid',
          ),
        ],
      );

      final results = await engine
          .evaluateErrorAware(
            _singleSelectPlan(),
            {'Source': input},
            _context(),
          )
          .toList();

      final result = results.single as EngineSuccess<ErrorAwareResultPage>;
      expect(result.value.hasErrors, isTrue);
      expect(result.value.issues.single.code, 'conversion.invalid');
      expect(result.value.maskedBatchForErrorAwareProcessing.rows.single.single,
          isA<NullValue>());
    });

    test('rejects peak input plus output memory over the operation budget', () async {
      final engine = StructuredTransformationEngine(
        handlers: {
          'selectColumns': (step, inputs, context) =>
              EngineResult<TransformErrorPageRecord>.success(inputs.single),
        },
      );
      final results = await engine
          .evaluateStructuredWithErrors(
            _singleSelectPlan(),
            {'Source': TransformErrorPage(batch: _textBatch(300), issues: const [])},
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
      final engine = StructuredTransformationEngine(
        handlers: {
          'selectColumns': (step, inputs, context) =>
              EngineResult<TransformErrorPageRecord>.success(inputs.single),
        },
      );
      final plan = _pipelineWithThreeSequentialSteps();
      final results = await engine
          .evaluateStructuredWithErrors(
            plan,
            {'Source': TransformErrorPage(batch: _textBatch(180), issues: const [])},
            _context(maxBytes: 500),
          )
          .toList();

      expect(results.single, isA<EngineSuccess<TransformErrorPage>>());
    });

    test('default composition includes basic and advanced handlers', () {
      final engine = StructuredTransformationEngine.withDefaultHandlers();

      expect(engine.handlers, contains('selectColumns'));
      expect(engine.handlers, contains('splitColumn'));
      expect(engine.handlers, isNot(contains('profile')));
    });

    test('folding seam fails explicitly without a D03 adapter', () {
      final engine = StructuredTransformationEngine(handlers: const {});
      final result = engine.foldStructured(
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
  });
}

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

TransformPlan _plan() => TransformPlan(
  schemaVersion: 2,
  revision: 0,
  declaredInputs: const ['Source'],
  steps: [
    TransformStep.structured(
      id: 'filtered',
      operator: 'filterRows',
      structuredArgs: {
        'predicate': RecordTransformArgument({
          'op': const ScalarTransformArgument(TextValue('and')),
          'args': ListTransformArgument([
            RecordTransformArgument({
              'op': const ScalarTransformArgument(TextValue('isNotNull')),
              'columnId': const ScalarTransformArgument(TextValue('amount')),
            }),
            RecordTransformArgument({
              'op': const ScalarTransformArgument(TextValue('gt')),
              'columnId': const ScalarTransformArgument(TextValue('amount')),
              'value': const ScalarTransformArgument(IntegerValue(0)),
            }),
          ]),
        }),
      },
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.source, id: 'Source'),
      ],
    ),
    TransformStep.structured(
      id: 'selected',
      operator: 'selectColumns',
      structuredArgs: {
        'columnIds': ListTransformArgument([
          const ScalarTransformArgument(TextValue('amount')),
        ]),
      },
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.step, id: 'filtered'),
      ],
    ),
  ],
);

QueryBatch _batch(TypedValue value, {bool partial = false}) => QueryBatch(
  columns: const [
    QueryColumn(
      id: 'amount',
      name: 'Amount',
      logicalType: 'integer',
      nullable: true,
    ),
  ],
  rows: <List<TypedValue>>[
    [value],
  ],
  partial: partial,
);

QueryBatch _textBatch(int length) => QueryBatch(
  columns: const [
    QueryColumn(
      id: 'amount',
      name: 'Amount',
      logicalType: 'text',
      nullable: true,
    ),
  ],
  rows: <List<TypedValue>>[
    [TextValue('x' * length)],
  ],
);

OperationContext _context({String? projectId, int maxBytes = 1024 * 1024}) => OperationContext(
  correlationId: 'pipeline-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  projectId: projectId,
  modelRevision: 0,
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: maxBytes,
    timeout: Duration(seconds: 20),
    maxConcurrency: 1,
  ),
);

final class _MemoryStorage implements StoragePort {
  final Map<String, ProjectDocument> _projects = {};

  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async => _projects[id];

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) async {
    final current = _projects[write.id];
    if (current == null || current.revision != write.expectedRevision) {
      throw StateError('stale revision');
    }
    final saved = ProjectDocument(
      id: write.id,
      name: write.name,
      schemaVersion: write.schemaVersion,
      revision: current.revision + 1,
      updatedAt: DateTime.utc(2030),
      modelRevision: write.modelRevision,
      refs: write.refs,
      data: write.data,
    );
    _projects[write.id] = saved;
    return saved;
  }

  @override
  Future<List<ProjectDocument>> listProjects(OperationContext context) async =>
      _projects.values.toList();

  @override
  Future<void> deleteProject(
    String id,
    int expectedRevision,
    OperationContext context,
  ) async {
    final current = _projects[id];
    if (current == null || current.revision != expectedRevision) {
      throw StateError('stale revision');
    }
    _projects.remove(id);
  }

  _MemoryStorage() {
    _projects['project-1'] = ProjectDocument(
      id: 'project-1',
      name: 'Test project',
      schemaVersion: 1,
      revision: 0,
      updatedAt: DateTime.utc(2030),
      modelRevision: 0,
      data: const {'unrelated': 'retained'},
    );
  }
}
