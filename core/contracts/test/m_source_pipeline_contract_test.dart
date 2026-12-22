import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('M source metadata is optional on legacy pipeline values', () {
    final pipeline = StoredTransformPipeline(
      projectId: 'project-1',
      pipelineId: 'pipeline-1',
      projectRevision: 4,
      plan: TransformPlan(schemaVersion: 2, revision: 2, steps: const []),
    );

    expect(pipeline.mSource, isNull);
  });

  test('M source repository is an additive pipeline repository contract', () {
    final Type repositoryType = MSourcePipelineRepositoryPort;
    expect(
      repositoryType.toString(),
      contains('MSourcePipelineRepositoryPort'),
    );
  });
}
