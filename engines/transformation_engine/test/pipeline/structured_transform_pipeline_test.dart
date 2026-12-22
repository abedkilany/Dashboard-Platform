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

    test('saves M source and compiled plan in the same project CAS', () async {
      final storage = _MemoryStorage();
      final repository = ProjectTransformPipelineRepository(storage: storage);
      final context = _context(projectId: 'project-1');
      const source = 'let\n    Source = "orders"\nin\n    Source';

      final saved = await repository.saveMSourcePipeline(
        'pipeline-1',
        _plan(),
        source,
        null,
        0,
        context,
      );
      expect(saved, isA<EngineSuccess<StoredTransformPipeline>>());
      final loaded = await repository.loadPipeline('pipeline-1', context);
      expect(loaded, isA<EngineSuccess<StoredTransformPipeline>>());
      final value = (loaded as EngineSuccess<StoredTransformPipeline>).value;
      expect(value.mSource, source);
      expect(value.projectRevision, 1);
      expect(
        storage._projects['project-1']?.data['transform.pipelines.v2'],
        isNotNull,
      );
    });

    test(
      'structured save clears M source to avoid plan/source drift',
      () async {
        final repository = ProjectTransformPipelineRepository(
          storage: _MemoryStorage(),
        );
        final context = _context(projectId: 'project-1');
        const source = 'let Source = 1 in Source';
        await repository.saveMSourcePipeline(
          'pipeline-1',
          _plan(),
          source,
          null,
          0,
          context,
        );
        final updated = await repository.savePipeline(
          'pipeline-1',
          _plan(revision: 1),
          0,
          1,
          context,
        );
        expect(updated, isA<EngineSuccess<StoredTransformPipeline>>());
        expect(
          (updated as EngineSuccess<StoredTransformPipeline>).value.mSource,
          isNull,
        );
      },
    );

    test('legacy records reopen with no editable M source', () async {
      final repository = ProjectTransformPipelineRepository(
        storage: _MemoryStorage(),
      );
      final saved = await repository.savePipeline(
        'pipeline-1',
        _plan(),
        null,
        0,
        _context(projectId: 'project-1'),
      );
      expect(saved, isA<EngineSuccess<StoredTransformPipeline>>());
      expect(
        (saved as EngineSuccess<StoredTransformPipeline>).value.mSource,
        isNull,
      );
    });

    test('rejects oversized M text before project mutation', () async {
      final storage = _MemoryStorage();
      final repository = ProjectTransformPipelineRepository(storage: storage);
      final saved = await repository.saveMSourcePipeline(
        'pipeline-1',
        _plan(),
        'a' * (64 * 1024 + 1),
        null,
        0,
        _context(projectId: 'project-1'),
      );
      expect(saved, isA<EngineFailed<StoredTransformPipeline>>());
      expect(storage._projects['project-1'], isNull);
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
  });
}

TransformPlan _plan({int revision = 0}) => TransformPlan(
  schemaVersion: 2,
  revision: revision,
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

OperationContext _context({String? projectId}) => OperationContext(
  correlationId: 'pipeline-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  projectId: projectId,
  modelRevision: 0,
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: 1024 * 1024,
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
