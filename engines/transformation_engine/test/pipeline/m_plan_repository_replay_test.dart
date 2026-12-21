import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:dashboard_transformation_engine/src/pipeline/project_pipeline_repository.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:test/test.dart';

import 'm_plan_repository_replay_support.dart';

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
    final storage = ProjectReplayStorage();
    final repository = ProjectTransformPipelineRepository(storage: storage);
    final context = planReplayContext();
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
        rows: const [
          [TextValue('42')],
        ],
        partial: false,
      ),
      issues: const [],
    );
    final direct = await engine.evaluateStructuredWithErrors(plan, {
      'Source': input,
    }, context).toList();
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

  test(
    'M V2 save, reopen, and replay preserves successful selected rows',
    () async {
      final parsed = MParser().parse(
        'let Selected = Table.SelectColumns(Source, {"amount"}) in Selected',
      );
      final plan = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 0).plan!;
      final repository = ProjectTransformPipelineRepository(
        storage: ProjectReplayStorage(),
      );
      final context = planReplayContext();
      final saved = await repository.savePipeline(
        'm-success',
        plan,
        null,
        0,
        context,
      );
      expect(saved, isA<EngineSuccess<StoredTransformPipeline>>());
      final reopened = await repository.loadPipeline('m-success', context);
      expect(reopened, isA<EngineSuccess<StoredTransformPipeline>>());
      final readback =
          (reopened as EngineSuccess<StoredTransformPipeline>).value;
      expect(
        TransformPlanV2Codec.encode(readback.plan),
        TransformPlanV2Codec.encode(plan),
      );

      final input = TransformErrorPage(
        batch: QueryBatch(
          columns: const [
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'integer',
              nullable: false,
            ),
            QueryColumn(
              id: 'other-id',
              name: 'other',
              logicalType: 'text',
              nullable: true,
            ),
          ],
          rows: const [
            [IntegerValue(2), TextValue('x')],
            [IntegerValue(5), TextValue('y')],
          ],
          warnings: const ['source.warning'],
          partial: false,
        ),
        issues: const [],
      );
      final engine = StructuredTransformationEngine.withDefaultHandlers();
      final direct = await engine.evaluateStructuredWithErrors(plan, {
        'Source': input,
      }, context).toList();
      final replayed = await engine
          .evaluatePersistedWithErrors(
            repository: repository,
            pipelineId: 'm-success',
            expectedRevision: 0,
            declaredInputs: {'Source': input},
            context: context,
          )
          .toList();

      expect(direct.single, isA<EngineSuccess<TransformErrorPage>>());
      expect(replayed.single, isA<EngineSuccess<TransformErrorPage>>());
      final directPage =
          (direct.single as EngineSuccess<TransformErrorPage>).value;
      final replayedPage =
          (replayed.single as EngineSuccess<TransformErrorPage>).value;
      expect(
        replayedPage.batch.columns.length,
        directPage.batch.columns.length,
      );
      expect(replayedPage.batch.columns.single.id, 'amount-id');
      expect(
        replayedPage.batch.columns.single.name,
        directPage.batch.columns.single.name,
      );
      expect(
        replayedPage.batch.columns.single.logicalType,
        directPage.batch.columns.single.logicalType,
      );
      expect(
        replayedPage.batch.columns.single.nullable,
        directPage.batch.columns.single.nullable,
      );
      expect(replayedPage.batch.rows, directPage.batch.rows);
      expect(replayedPage.batch.warnings, directPage.batch.warnings);
      expect(replayedPage.batch.partial, directPage.batch.partial);
      expect(replayedPage.issues, directPage.issues);
    },
  );
}
