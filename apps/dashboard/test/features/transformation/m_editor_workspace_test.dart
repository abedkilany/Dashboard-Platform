import 'dart:async';

import 'package:dashboard_app/features/transformation/m_editor/m_editor_session.dart';
import 'package:dashboard_app/features/transformation/m_editor/m_editor_workspace.dart';
import 'package:dashboard_transformation_engine/transformation_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('shows source-located validation diagnostics', (tester) async {
    final session = _session(_MSourceRepository());
    final results = _EditorResults();
    addTearDown(results.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MEditorWorkspace(
          session: session,
          results: results,
          resolveInputs: _resolveInputs,
          sourceAliases: const {'Source': 'Orders'},
        ),
      ),
    );
    await tester.enterText(
      find.byType(TextField).at(1),
      'let Output = Table.SelectColumns(Source, {"amount" in Output',
    );
    await tester.tap(find.text('Validate'));
    await tester.pumpAndSettle();

    expect(find.text('Query validation failed.'), findsOneWidget);
    expect(find.textContaining('line 1, column'), findsOneWidget);
  });

  testWidgets('saves and reopens the exact editable M text', (tester) async {
    final repository = _MSourceRepository();
    final results = _EditorResults();
    addTearDown(results.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MEditorWorkspace(
          session: _session(repository),
          results: results,
          resolveInputs: _resolveInputs,
          sourceAliases: const {'Source': 'Orders'},
        ),
      ),
    );
    expect(find.text('Source → Orders'), findsOneWidget);
    const source =
        'let Output = Table.SelectColumns(Source, {"amount"}) in Output';
    await tester.enterText(find.byType(TextField).at(0), 'pipeline-1');
    await tester.enterText(find.byType(TextField).at(1), source);
    await tester.tap(find.text('Save query'));
    await tester.pumpAndSettle();
    expect(repository.stored?.mSource, source);

    await tester.enterText(
      find.byType(TextField).at(1),
      'let Output = Source in Output',
    );
    await tester.tap(find.text('Open saved query'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
      source,
    );
    expect(find.text('Saved query opened.'), findsOneWidget);
  });

  testWidgets('locks actions while executing and clears output on revocation', (
    tester,
  ) async {
    final repository = _MSourceRepository();
    final results = _EditorResults()..deriveGate = Completer<void>();
    addTearDown(results.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MEditorWorkspace(
          session: _session(repository),
          results: results,
          resolveInputs: _resolveInputs,
          sourceAliases: const {'Source': 'Orders'},
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).at(0), 'pipeline-1');
    await tester.enterText(
      find.byType(TextField).at(1),
      'let Output = Table.SelectColumns(Source, {"amount"}) in Output',
    );
    await tester.tap(find.text('Save query'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Execute with current authority'));
    await tester.pump();

    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    results.deriveGate!.complete();
    await tester.pumpAndSettle();

    expect(find.text('safe-result'), findsOneWidget);
    results.revoke(QueryResultRef('opaque-derived-result-001'));
    await tester.pumpAndSettle();

    expect(find.text('safe-result'), findsNothing);
    expect(find.text('Execution access was revoked.'), findsOneWidget);
  });

  testWidgets(
    'uses an authorized folded result before resolving local inputs',
    (tester) async {
      final repository = _MSourceRepository();
      final results = _EditorResults();
      addTearDown(results.dispose);
      var inputResolutions = 0;
      var foldAttempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MEditorWorkspace(
            session: _session(repository),
            results: results,
            resolveInputs: (pipeline, context) async {
              inputResolutions++;
              return _resolveInputs(pipeline, context);
            },
            tryFold: (pipeline, context) async {
              foldAttempts++;
              context.checkActive();
              return MEditorFoldExecuted(
                QueryResultRef('opaque-derived-result-001'),
              );
            },
            sourceAliases: const {'Source': 'Orders'},
          ),
        ),
      );
      await _saveAndExecute(tester);

      expect(foldAttempts, 1);
      expect(inputResolutions, 0);
      expect(results.deriveCalls, 0);
      expect(find.text('safe-result'), findsOneWidget);
    },
  );

  testWidgets(
    'falls back to bounded local execution when folding is unavailable',
    (tester) async {
      final repository = _MSourceRepository();
      final results = _EditorResults();
      addTearDown(results.dispose);
      var inputResolutions = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MEditorWorkspace(
            session: _session(repository),
            results: results,
            resolveInputs: (pipeline, context) async {
              inputResolutions++;
              return _resolveInputs(pipeline, context);
            },
            tryFold: (pipeline, context) async =>
                const MEditorFoldUnavailable('folding.unsupportedPlan'),
            sourceAliases: const {'Source': 'Orders'},
          ),
        ),
      );
      await _saveAndExecute(tester);

      expect(inputResolutions, 1);
      expect(results.deriveCalls, 1);
      expect(find.text('safe-result'), findsOneWidget);
    },
  );

  testWidgets('does not retry a rejected fold through local execution', (
    tester,
  ) async {
    final repository = _MSourceRepository();
    final results = _EditorResults();
    addTearDown(results.dispose);
    var inputResolutions = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MEditorWorkspace(
          session: _session(repository),
          results: results,
          resolveInputs: (pipeline, context) async {
            inputResolutions++;
            return _resolveInputs(pipeline, context);
          },
          tryFold: (pipeline, context) async => const MEditorFoldRejected(
            EngineFailure(
              code: 'query.access_revoked',
              message: 'The current grant is no longer valid.',
            ),
          ),
          sourceAliases: const {'Source': 'Orders'},
        ),
      ),
    );
    await _saveAndExecute(tester);

    expect(inputResolutions, 0);
    expect(results.deriveCalls, 0);
    expect(
      find.text('Authorized execution was denied: query.access_revoked'),
      findsOneWidget,
    );
  });
}

Future<void> _saveAndExecute(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).at(0), 'pipeline-1');
  await tester.enterText(
    find.byType(TextField).at(1),
    'let Output = Table.SelectColumns(Source, {"amount"}) in Output',
  );
  await tester.tap(find.text('Save query'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Execute with current authority'));
  await tester.pumpAndSettle();
}

MEditorSession _session(_MSourceRepository repository) => MEditorSession(
  pipelines: repository,
  newContext: _context,
  resolveProjectRevision: (_) async => 12,
  resolveCompiler: (context) async {
    context.checkActive();
    return MSourceCompiler(
      columnIdsByName: const {'amount': 'amount-id'},
      logicalTypesByName: const {'amount': 'integer'},
    );
  },
);

Future<Map<String, List<QueryResultRef>>?> _resolveInputs(
  StoredTransformPipeline pipeline,
  OperationContext context,
) async {
  context.checkActive();
  return {
    for (final source in pipeline.plan.declaredInputs)
      source: [QueryResultRef('opaque-source-result-001')],
  };
}

OperationContext _context() => OperationContext(
  correlationId: 'm-editor-widget',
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
  StoredTransformPipeline? stored;

  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  ) async {
    context.checkActive();
    if (stored case final current? when current.pipelineId == pipelineId) {
      return EngineResult.success(current);
    }
    return const EngineResult.failure(
      EngineFailure(code: 'pipeline.missing', message: 'Missing.'),
    );
  }

  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) => saveMSourcePipeline(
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

final class _EditorResults implements ErrorAwareQueryResultsPort {
  final _revocations = StreamController<QueryResultRevocation>.broadcast();
  Completer<void>? deriveGate;
  int deriveCalls = 0;

  void revoke(QueryResultRef ref) {
    _revocations.add(
      QueryResultRevocation(
        ref: ref,
        reason: QueryResultRevocationReason.grantChanged,
      ),
    );
  }

  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(
    TransformPlanIdentity planIdentity,
    TransformPlan plan,
    Map<String, List<QueryResultRef>> declaredInputs,
    OperationContext context,
  ) async* {
    deriveCalls++;
    context.checkActive();
    await deriveGate?.future;
    yield EngineResult.success(QueryResultRef('opaque-derived-result-001'));
  }

  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  ) async => EngineResult.success(_lease(ref));

  @override
  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => EngineResult.success(null);

  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) =>
      _revocations.stream;

  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => EngineResult.success(null);

  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  ) => throw UnimplementedError();

  @override
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(
    QueryResultRef ref,
    OperationContext context,
  ) => throw UnimplementedError();

  @override
  Future<EngineResult<void>> releaseResultOwnership(
    QueryResultOwnershipRef ownership,
    OperationContext context,
  ) => throw UnimplementedError();

  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) => const Stream.empty();

  void dispose() => unawaited(_revocations.close());
}

ResultPageLease _lease(QueryResultRef ref) {
  const generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-1',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: 'source-1',
  );
  final privacy = SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'dashboard.query',
    audienceId: 'analyst',
    evidenceId: 'privacy-evidence-1',
  );
  return ResultPageLease(
    ref: ref,
    requestId: 'request-1',
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: null,
    modelRevision: 12,
    intent: ResultReadIntent.query,
    schemas: [
      ResultSchemaProvenance(
        session: const SessionRef('opaque-session-0001'),
        generation: generation,
        databaseId: 'database-1',
        schemaRevision: 1,
        schemaFingerprint: 'schema-fingerprint-1',
        privacy: privacy,
        grants: [PermissionGrantRef('opaque-grant-0001')],
      ),
    ],
    authorizedColumnIds: const {'amount-id'},
    parentResults: const [],
    page: ErrorAwareResultPage(
      maskedBatch: QueryBatch(
        columns: const [
          QueryColumn(id: 'amount-id', name: 'amount', logicalType: 'text'),
        ],
        rows: const [
          [TextValue('safe-result')],
        ],
        partial: false,
      ),
      issues: const [],
    ),
    expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    transformPlanIdentity: TransformPlanIdentity(
      pipelineId: 'pipeline-1',
      revision: 0,
      schemaVersion: 2,
    ),
  );
}
