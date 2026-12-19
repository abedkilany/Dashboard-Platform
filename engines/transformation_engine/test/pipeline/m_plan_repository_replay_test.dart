import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:dashboard_transformation_engine/src/pipeline/project_pipeline_repository.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  test('M V2 plan saves, reopens exactly, and replays the same controlled failure', () async {
    final parsed = MParser().parse(
      'let Selected = Table.SelectColumns(Source, {"amount"}) in Selected',
    );
    final compiled = MTransformPlanCompiler(
      columnIdsByName: const {'amount': 'amount-id'},
    ).compile(parsed.query!, revision: 0);
    expect(parsed.isSuccess, isTrue);
    expect(compiled.isSuccess, isTrue);
    final plan = compiled.plan!;
    final storage = _ProjectStorage();
    final repository = ProjectTransformPipelineRepository(storage: storage);
    final context = _context();
    final saved = await repository.savePipeline(
      'm-pipeline',
      plan,
      null,
      0,
      context,
    );
    expect(saved, isA<EngineSuccess<StoredTransformPipeline>>());

    final reopened = await repository.loadPipeline('m-pipeline', context);
    expect(reopened, isA<EngineSuccess<StoredTransformPipeline>>());
    final readback = (reopened as EngineSuccess<StoredTransformPipeline>).value;
    expect(
      TransformPlanV2Codec.encode(readback.plan),
      TransformPlanV2Codec.encode(plan),
    );
    expect(readback.plan.revision, 0);
    expect(readback.plan.schemaVersion, 2);
    expect(readback.projectRevision, 1);
    expect(readback.identity.pipelineId, 'm-pipeline');
    expect(readback.pipelineId, 'm-pipeline');

    final seenSteps = <String>[];
    final engine = StructuredTransformationEngine(
      handlers: {
        'selectColumns': (step, inputs, operationContext) {
          seenSteps.add(step.id);
          final ids = step.structuredArgs['columnIds'] as ListTransformArgument;
          final selected = (ids.values.single as ScalarTransformArgument).value;
          return EngineResult<TransformErrorPageRecord>.failure(
            EngineFailure(
              code:
                  'fixture.replay.${(selected as TextValue).value.replaceAll('-', '_')}',
              message: 'Controlled failure for replay equivalence.',
            ),
          );
        },
      },
    );
    final input = TransformErrorPage(
      batch: QueryBatch(
        columns: const [
          QueryColumn(
            id: 'amount-id',
            name: 'amount',
            logicalType: 'text',
            nullable: false,
          ),
        ],
        rows: const [[TextValue('42')]],
      ),
      issues: const [],
    );
    final direct = await engine
        .evaluateStructuredWithErrors(plan, {'Source': input}, context)
        .toList();
    final replayed = await engine
        .evaluatePersistedWithErrors(
          repository: repository,
          pipelineId: 'm-pipeline',
          expectedRevision: 0,
          declaredInputs: {'Source': input},
          context: context,
        )
        .toList();

    expect(direct.single, isA<EngineFailed<TransformErrorPage>>());
    expect(replayed.single, isA<EngineFailed<TransformErrorPage>>());
    expect(
      (direct.single as EngineFailed<TransformErrorPage>).failure.code,
      'fixture.replay.amount_id',
    );
    expect(
      (replayed.single as EngineFailed<TransformErrorPage>).failure.code,
      (direct.single as EngineFailed<TransformErrorPage>).failure.code,
    );
    expect(seenSteps, ['Selected', 'Selected']);
  });
}

OperationContext _context() => OperationContext(
  correlationId: 'm-plan-replay',
  projectId: 'project-m',
  modelRevision: 0,
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: 4096,
    timeout: Duration(seconds: 10),
    maxConcurrency: 1,
  ),
);

final class _ProjectStorage implements StoragePort {
  final Map<String, ProjectDocument> projects = {
    'project-m': ProjectDocument(
      id: 'project-m',
      name: 'M replay fixture',
      schemaVersion: 1,
      revision: 0,
      updatedAt: DateTime.utc(2030),
      modelRevision: 0,
      data: const {},
    ),
  };

  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async => projects[id];

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) async {
    final current = projects[write.id];
    if (current == null || current.revision != write.expectedRevision) {
      throw StateError('stale project write');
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
    projects[write.id] = saved;
    return saved;
  }

  @override
  Future<List<ProjectDocument>> listProjects(OperationContext context) async =>
      projects.values.toList();

  @override
  Future<void> deleteProject(
    String id,
    int expectedRevision,
    OperationContext context,
  ) async {
    final current = projects[id];
    if (current == null || current.revision != expectedRevision) {
      throw StateError('stale project delete');
    }
    projects.remove(id);
  }
}
