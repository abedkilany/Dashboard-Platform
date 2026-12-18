import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

const _generation = SourceGenerationStamp(
  projectId: 'fixture-project',
  profileId: 'fixture-profile',
  incarnationId: '0123456789abcdef0123456789abcdef',
  profileRevision: 1,
  sourceId: 'fixture-source',
);

QueryBatch _batch({TypedValue value = const NullValue(), String? cursor}) =>
    QueryBatch(
      columns: const [
        QueryColumn(id: 'a', name: 'A', logicalType: 'integer'),
        QueryColumn(id: 'b', name: 'B', logicalType: 'integer'),
      ],
      rows: [
        [value, const NullValue()],
      ],
      continuation: cursor,
      partial: false,
    );

const _issue = ResultCellIssue(
  rowIndex: 0,
  columnId: 'a',
  code: 'conversion.invalid',
);

ResultSchemaProvenance _schema(String databaseId) => ResultSchemaProvenance(
  session: const SessionRef('fixture-session'),
  generation: _generation,
  databaseId: databaseId,
  schemaRevision: 1,
  schemaFingerprint: 'fixture-fingerprint-$databaseId',
  privacy: SourcePrivacyStamp(
    generation: _generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'fixture-purpose',
    audienceId: 'fixture-audience',
    evidenceId: 'fixture-evidence',
  ),
  grants: [PermissionGrantRef('fixture_grant_ref_001')],
);

ResultPageLease _lease(
  ErrorAwareResultPage page, {
  ResultReadIntent intent = ResultReadIntent.query,
  List<QueryResultRef>? parents,
  List<ResultSchemaProvenance>? schemas,
  Set<ColumnId> columns = const {'a', 'b'},
}) => ResultPageLease(
  ref: QueryResultRef('fixture_result_ref_001'),
  requestId: 'fixture-request',
  projectId: 'fixture-project',
  principalId: 'fixture-principal',
  roleId: null,
  modelRevision: 1,
  intent: intent,
  schemas: schemas ?? [_schema('database-a')],
  authorizedColumnIds: columns,
  parentResults: parents ?? [QueryResultRef('fixture_parent_ref_001')],
  queryPlanIdentity: QueryPlanIdentity(
    planId: 'fixture_query_plan_identity_001',
    revision: 1,
    schemaFingerprint: 'fixture-schema-fingerprint',
  ),
  transformPlanIdentity: TransformPlanIdentity(
    pipelineId: 'fixture-pipeline-001',
    revision: 1,
    schemaVersion: 2,
  ),
  page: page,
  expiresAt: DateTime.utc(2026, 12, 18, 0, 0, 30),
);

RegisteredVisualLease _visual(
  VisualData data, {
  List<VisualSelectionHandle> selections = const [],
}) => RegisteredVisualLease(
  ref: RegisteredVisualRef('fixture_visual_ref_001'),
  visualId: 'fixture-visual',
  visualRevision: 1,
  projectId: 'fixture-project',
  principalId: 'fixture-principal',
  roleId: null,
  modelRevision: 1,
  results: [QueryResultRef('fixture_result_ref_001')],
  data: data,
  selections: selections,
  expiresAt: DateTime.utc(2026, 12, 18, 0, 0, 30),
);

void main() {
  test('R2 errors remain distinct from real null and deny raw reads', () {
    final page = ErrorAwareResultPage(
      maskedBatch: _batch(),
      issues: const [_issue],
    );
    expect(page.hasErrors, isTrue);
    expect(page.issues.single.columnId, 'a');
    expect(
      page.maskedBatchForErrorAwareProcessing.rows.single[1],
      isA<NullValue>(),
    );
    expect(page.requireCleanBatch, throwsStateError);
    final clean = ErrorAwareResultPage(maskedBatch: _batch(), issues: []);
    expect(clean.requireCleanBatch().rows.single.first, isA<NullValue>());
    expect(clean.hasErrors, isFalse);
  });

  test('R2 duplicate, unknown, out-of-range and unmasked issues reject', () {
    for (final issues in [
      const [_issue, _issue],
      const [
        ResultCellIssue(
          rowIndex: 0,
          columnId: 'missing',
          code: 'operator.error',
        ),
      ],
      const [
        ResultCellIssue(rowIndex: 1, columnId: 'a', code: 'operator.error'),
      ],
      const [
        ResultCellIssue(rowIndex: 0, columnId: 'a', code: 'raw.provider.error'),
      ],
    ]) {
      expect(
        () => ErrorAwareResultPage(maskedBatch: _batch(), issues: issues),
        throwsArgumentError,
      );
    }
    expect(
      () => ErrorAwareResultPage(
        maskedBatch: _batch(value: const IntegerValue(7)),
        issues: const [_issue],
      ),
      throwsArgumentError,
    );
  });

  test('R2 page copies error list and counts issue bytes', () {
    final source = <ResultCellIssue>[_issue];
    final page = ErrorAwareResultPage(maskedBatch: _batch(), issues: source);
    final clean = ErrorAwareResultPage(maskedBatch: _batch(), issues: []);
    source.clear();
    expect(page.issues, hasLength(1));
    expect(page.measuredBytes, greaterThan(clean.measuredBytes));
    expect(page.issues.clear, throwsUnsupportedError);
    expect(
      () => ErrorAwareResultPage(
        maskedBatch: _batch(value: TextValue(List.filled(800000, 'x').join())),
        issues: [],
      ),
      throwsArgumentError,
    );
  });

  test(
    'R2 page continuation is incomplete and lease keeps database tuples',
    () {
      final page = ErrorAwareResultPage(
        maskedBatch: _batch(cursor: 'next-page'),
        issues: [],
      );
      expect(page.complete, isFalse);
      expect(
        _lease(
          page,
          schemas: [_schema('database-a'), _schema('database-b')],
        ).schemas,
        hasLength(2),
      );
      expect(
        () => _lease(
          page,
          schemas: [_schema('database-a'), _schema('database-a')],
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'R2 derived error and column scope require lineage; preview cannot derive',
    () {
      final page = ErrorAwareResultPage(
        maskedBatch: _batch(),
        issues: const [_issue],
      );
      expect(_lease(page).parentResults, hasLength(1));
      expect(() => _lease(page, parents: []), throwsArgumentError);
      expect(() => _lease(page, columns: {'b'}), throwsArgumentError);
      expect(
        () => _lease(page, intent: ResultReadIntent.preview),
        throwsArgumentError,
      );
      final clean = ErrorAwareResultPage(maskedBatch: _batch(), issues: []);
      expect(
        () => _lease(clean, intent: ResultReadIntent.preview),
        throwsArgumentError,
      );
      expect(
        _lease(clean, intent: ResultReadIntent.preview, parents: []).intent,
        ResultReadIntent.preview,
      );
    },
  );

  test('R2 visual snapshot recursively copies mutable nested payload', () {
    final point = <String, Object?>{'value': 5};
    final series = <Object?>[point];
    final data = VisualData(
      schemaVersion: 1,
      fields: {'state': 'ready', 'kind': 'column', 'series': series},
    );
    final lease = _visual(data);
    point['value'] = 999;
    series.clear();
    final storedSeries = lease.data.fields['series']! as List<Object?>;
    final storedPoint = storedSeries.single! as Map<String, Object?>;
    expect(storedPoint['value'], 5);
    expect(storedSeries.clear, throwsUnsupportedError);
    expect(() => storedPoint['value'] = 8, throwsUnsupportedError);
  });

  test(
    'R2 visual shape rejects fixture, nonfinite and duplicate selections',
    () {
      VisualData data(Object? value, String state) => VisualData(
        schemaVersion: 1,
        fields: {'state': state, 'kind': 'line', 'value': value},
      );
      expect(() => _visual(data(1, 'fixture')), throwsArgumentError);
      expect(() => _visual(data(double.nan, 'ready')), throwsArgumentError);
      final selection = VisualSelectionHandle(
        elementKey: '["chart","revenue",0]',
        ref: VisualSelectionRef('fixture_selection_001'),
      );
      expect(
        () => _visual(data(1, 'ready'), selections: [selection, selection]),
        throwsArgumentError,
      );
      expect(
        _visual(
          data(1, 'ready'),
          selections: [selection],
        ).selections.single.ref.value,
        'fixture_selection_001',
      );
      expect(() => RegisteredVisualRef('bad'), throwsArgumentError);
    },
  );
}
