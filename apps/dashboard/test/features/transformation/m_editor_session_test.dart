import 'dart:async';

import 'package:dashboard_app/features/transformation/m_editor/'
    'm_editor_session.dart';
import 'package:dashboard_transformation_engine/transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'validates current text and preserves parser source locations',
    () async {
      final session = _session(_MSourceRepository());
      session.edit(
        'let\n  Output = Table.SelectColumns(Source, {"x" in Output',
      );

      final result = await session.compile();

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.line, 2);
      expect(result.diagnostics.single.column, greaterThan(1));
    },
  );

  test(
    'saves M text and compiled plan together using current revisions',
    () async {
      final repository = _MSourceRepository();
      final session = _session(repository);
      const source =
          'let Output = Table.SelectColumns(Source, {"amount"}) in Output';
      session.edit(source);

      final result = await session.save('pipeline-1');

      expect(result, isA<EngineSuccess<StoredTransformPipeline>>());
      expect(repository.savedSource, source);
      expect(repository.savedPlan?.revision, 0);
      expect(repository.expectedPipelineRevision, isNull);
      expect(repository.expectedProjectRevision, 12);
      expect(repository.stored?.mSource, source);
    },
  );

  test(
    'reopens the saved M query without rendering a plan as source',
    () async {
      const source =
          'let Output = Table.SelectColumns(Source, {"amount"}) in Output';
      final repository = _MSourceRepository(
        stored: StoredTransformPipeline(
          projectId: 'project-1',
          pipelineId: 'pipeline-1',
          projectRevision: 12,
          plan: TransformPlan(schemaVersion: 2, revision: 3, steps: const []),
          mSource: source,
        ),
      );
      final session = _session(repository);

      final opened = await session.open('pipeline-1');

      expect(opened, isA<EngineSuccess<StoredTransformPipeline>>());
      expect(session.text, source);
      expect(session.openedPipeline?.plan.revision, 3);
    },
  );

  test(
    'legacy pipeline without M text cannot be edited as an M document',
    () async {
      final repository = _MSourceRepository(
        stored: StoredTransformPipeline(
          projectId: 'project-1',
          pipelineId: 'pipeline-1',
          projectRevision: 12,
          plan: TransformPlan(schemaVersion: 2, revision: 3, steps: const []),
        ),
      );
      final session = _session(repository);

      final opened = await session.open('pipeline-1');

      expect(opened, isA<EngineFailed<StoredTransformPipeline>>());
      expect(session.text, isEmpty);
    },
  );

  test('does not overwrite a stale revision after concurrent edits', () async {
    final repository = _MSourceRepository(
      failure: const EngineFailure(
        code: 'project.conflict',
        message: 'Revision conflict.',
        retryable: true,
      ),
    );
    final session = _session(repository);
    session.edit('let Output = Source in Output');

    final saved = await session.save('pipeline-1');

    expect(saved, isA<EngineFailed<StoredTransformPipeline>>());
    expect(repository.expectedPipelineRevision, isNull);
    expect(
      (saved as EngineFailed<StoredTransformPipeline>).failure.code,
      'project.conflict',
    );
  });

  test(
    'discards a compile result when the editor changes during schema lookup',
    () async {
      final ready = Completer<MSourceCompiler?>();
      final session = MEditorSession(
        pipelines: _MSourceRepository(),
        newContext: _context,
        resolveProjectRevision: (_) async => 12,
        resolveCompiler: (_) => ready.future,
      );
      session.edit('let Output = Source in Output');
      final pending = session.compile();
      session.edit('let Output = Source in Output');
      ready.complete(MSourceCompiler(columnIdsByName: const {}));

      final result = await pending;

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'm.editChangedDuringCompile');
    },
  );

  test(
    'does not persist source text that differs from the compiled edit',
    () async {
      final projectRevision = Completer<int?>();
      final revisionRequested = Completer<void>();
      final repository = _MSourceRepository();
      final session = MEditorSession(
        pipelines: repository,
        newContext: _context,
        resolveProjectRevision: (_) {
          revisionRequested.complete();
          return projectRevision.future;
        },
        resolveCompiler: (context) async {
          context.checkActive();
          return MSourceCompiler(
            columnIdsByName: const {'amount': 'amount-id'},
          );
        },
      );
      session.edit(
        'let Output = Table.SelectColumns(Source, {"amount"}) in Output',
      );
      final saving = session.save('pipeline-1');
      await revisionRequested.future;
      session.edit('let Output = Source in Output');
      projectRevision.complete(12);

      final result = await saving;

      expect(result, isA<EngineFailed<StoredTransformPipeline>>());
      expect(repository.savedSource, isNull);
      expect(
        (result as EngineFailed<StoredTransformPipeline>).failure.code,
        'm.editChangedDuringSave',
      );
    },
  );
}

MEditorSession _session(_MSourceRepository repository) => MEditorSession(
  pipelines: repository,
  newContext: _context,
  resolveProjectRevision: (_) async => 12,
  resolveCompiler: (context) async {
    context.checkActive();
    return MSourceCompiler(columnIdsByName: const {'amount': 'amount-id'});
  },
);

OperationContext _context() => OperationContext(
  correlationId: 'm-editor-session',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'principal-1',
  sourceScope: const ['source-1'],
  modelRevision: 12,
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: 4096,
    timeout: Duration(seconds: 10),
    maxConcurrency: 1,
  ),
);

final class _MSourceRepository implements MSourcePipelineRepositoryPort {
  _MSourceRepository({this.stored, this.failure});

  StoredTransformPipeline? stored;
  final EngineFailure? failure;
  String? savedSource;
  TransformPlan? savedPlan;
  int? expectedPipelineRevision;
  int? expectedProjectRevision;

  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  ) async {
    context.checkActive();
    final current = stored;
    if (current == null || current.pipelineId != pipelineId) {
      return const EngineResult.failure(
        EngineFailure(code: 'pipeline.missing', message: 'Missing.'),
      );
    }
    return EngineResult.success(current);
  }

  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) async => saveMSourcePipeline(
    pipelineId,
    plan,
    '',
    expectedPipelineRevision,
    expectedProjectRevision,
    context,
  );

  @override
  Future<EngineResult<StoredTransformPipeline>> saveMSourcePipeline(
    String pipelineId,
    TransformPlan plan,
    String mSource,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) async {
    context.checkActive();
    this.expectedPipelineRevision = expectedPipelineRevision;
    this.expectedProjectRevision = expectedProjectRevision;
    savedPlan = plan;
    savedSource = mSource;
    if (failure case final value?) {
      return EngineResult.failure(value);
    }
    final value = StoredTransformPipeline(
      projectId: context.projectId!,
      pipelineId: pipelineId,
      projectRevision: expectedProjectRevision + 1,
      plan: plan,
      mSource: mSource,
    );
    stored = value;
    return EngineResult.success(value);
  }
}
