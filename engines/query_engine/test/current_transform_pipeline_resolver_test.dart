import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/current_transform_pipeline_resolver.dart';
import 'package:test/test.dart';

void main() {
  test(
    'returns only the repository stored V2 plan with current identity',
    () async {
      final stored = _stored();
      final resolver = RepositoryCurrentTransformPipelineResolver(
        repository: _Repository(stored),
      );
      final result = await resolver.resolve(
        'pipeline-1',
        expectedRevision: 4,
        context: _context(),
      );
      expect(result, isA<EngineSuccess<StoredTransformPipeline>>());
      expect(
        (result as EngineSuccess<StoredTransformPipeline>).value,
        same(stored),
      );
    },
  );

  test('denies wrong project, key, schema, or revision', () async {
    final stored = _stored();
    final resolver = RepositoryCurrentTransformPipelineResolver(
      repository: _Repository(stored),
    );
    for (final input in [
      ('pipeline-1', 3, _context()),
      ('other-pipeline', 4, _context()),
      ('pipeline-1', 4, _context(projectId: 'other-project')),
    ]) {
      final result = await resolver.resolve(
        input.$1,
        expectedRevision: input.$2,
        context: input.$3,
      );
      expect(result, isA<EngineFailed<StoredTransformPipeline>>());
    }
  });
}

StoredTransformPipeline _stored() => StoredTransformPipeline(
  projectId: 'project-1',
  pipelineId: 'pipeline-1',
  projectRevision: 8,
  plan: TransformPlan(
    schemaVersion: 2,
    revision: 4,
    declaredInputs: const ['source-1'],
    steps: [
      TransformStep.structured(
        id: 'step-1',
        operator: 'select',
        structuredArgs: const {},
        inputRefs: const [
          TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
        ],
      ),
    ],
  ),
);

OperationContext _context({String projectId = 'project-1'}) => OperationContext(
  correlationId: 'transform-resolution',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: projectId,
  principalId: 'principal-1',
  sourceScope: const ['source-1'],
  modelRevision: 7,
);

final class _Repository implements TransformPipelineRepositoryPort {
  _Repository(this.stored);
  final StoredTransformPipeline stored;

  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  ) async => EngineResult.success(stored);

  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) async => EngineResult.success(stored);
}
