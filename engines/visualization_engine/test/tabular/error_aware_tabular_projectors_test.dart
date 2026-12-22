import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/tabular/error_aware_tabular_projectors.dart';
import 'package:dashboard_visualization_engine/src/tabular/tabular_visual_projectors.dart';
import 'package:test/test.dart';

const _generation = SourceGenerationStamp(
  projectId: 'project-fixture',
  profileId: 'profile-fixture',
  incarnationId: '0123456789abcdef0123456789abcdef',
  profileRevision: 1,
  sourceId: 'source-fixture',
);

ResultSchemaProvenance _schema() => ResultSchemaProvenance(
  session: const SessionRef('session-fixture'),
  generation: _generation,
  databaseId: 'database-fixture',
  schemaRevision: 1,
  schemaFingerprint: 'fingerprint-fixture',
  privacy: SourcePrivacyStamp(
    generation: _generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'purpose-fixture',
    audienceId: 'audience-fixture',
    evidenceId: 'evidence-fixture',
  ),
  grants: [PermissionGrantRef('grant_fixture_001')],
);

ResultPageLease _lease({
  required String ref,
  required QueryBatch batch,
  List<ResultCellIssue> issues = const <ResultCellIssue>[],
  List<QueryResultRef>? parentResults,
  bool omitQueryPlanIdentity = false,
  int pageOrdinal = 0,
  String? executionId,
  String? requestedCursor,
  int transformSchemaVersion = 2,
}) => ResultPageLease(
  ref: QueryResultRef(ref),
  requestId: 'request-$ref',
  projectId: 'project-fixture',
  principalId: 'principal-fixture',
  roleId: null,
  modelRevision: 1,
  intent: ResultReadIntent.query,
  schemas: [_schema()],
  authorizedColumnIds: batch.columns.map((column) => column.id).toSet(),
  parentResults: parentResults ?? [QueryResultRef('parent_fixture_001')],
  queryPlanIdentity: omitQueryPlanIdentity
      ? null
      : QueryPlanIdentity(
          planId: 'query_plan_fixture_001',
          revision: 1,
          schemaFingerprint: 'fingerprint-fixture',
        ),
  transformPlanIdentity: TransformPlanIdentity(
    pipelineId: 'pipeline_fixture_001',
    revision: 1,
    schemaVersion: transformSchemaVersion,
  ),
  pageOrdinal: pageOrdinal,
  executionId: executionId,
  requestedCursor: requestedCursor,
  page: ErrorAwareResultPage(maskedBatch: batch, issues: issues),
  expiresAt: DateTime.utc(2026, 12, 18, 18),
);

VisualSpec _spec(String type, List<VisualBinding> bindings) => VisualSpec(
  id: 'visual-fixture',
  type: type,
  bindings: bindings,
  format: FormatSpec(
    schemaVersion: 1,
    fields: const <String, Object?>{'kind': 'number'},
  ),
  style: VisualStyle(
    schemaVersion: 1,
    fields: type == 'matrix'
        ? const <String, Object?>{'aggregation': 'sum'}
        : const <String, Object?>{},
  ),
  interaction: VisualInteraction(
    schemaVersion: 1,
    fields: const <String, Object?>{},
  ),
  revision: 1,
);

void main() {
  test('default projector registration covers table and matrix only', () {
    expect(TabularVisualProjectors.defaultProjectors.keys.toSet(), <String>{
      'table',
      'matrix',
    });
  });

  test(
    'table combines a resolved cursor chain and preserves masked issues',
    () {
      const columns = <QueryColumn>[
        QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
      ];
      final result = ErrorAwareTabularProjectors.table(
        _spec('table', const <VisualBinding>[
          VisualBinding(role: 'value', columnId: 'amount'),
        ]),
        <ResultPageLease>[
          _lease(
            ref: 'result_fixture_page_1',
            batch: QueryBatch(
              partial: false,
              columns: columns,
              rows: const <List<TypedValue>>[
                <TypedValue>[DecimalValue('1.25')],
              ],
              continuation: 'cursor-fixture-001',
            ),
            executionId: 'execution-fixture-0001',
          ),
          _lease(
            ref: 'result_fixture_page_2',
            batch: QueryBatch(
              partial: false,
              columns: columns,
              rows: const <List<TypedValue>>[
                <TypedValue>[NullValue()],
              ],
            ),
            issues: const <ResultCellIssue>[
              ResultCellIssue(
                rowIndex: 0,
                columnId: 'amount',
                code: 'conversion.invalid',
              ),
            ],
            pageOrdinal: 1,
            executionId: 'execution-fixture-0001',
            requestedCursor: 'cursor-fixture-001',
          ),
        ],
        allPagesResolved: true,
      );

      expect(result, isA<EngineSuccess<VisualData>>());
      final visual = (result as EngineSuccess<VisualData>).value;
      expect(visual.fields['state'], 'ready');
      expect(visual.fields['sourcePageCount'], 2);
      expect(visual.fields['issues'], <Object?>[
        <String, Object?>{
          'rowIndex': 1,
          'columnId': 'amount',
          'code': 'conversion.invalid',
        },
      ]);
    },
  );

  test('accepts derived table results with transform identity and parents', () {
    final result = ErrorAwareTabularProjectors.table(
      _spec('table', const <VisualBinding>[
        VisualBinding(role: 'value', columnId: 'amount'),
      ]),
      <ResultPageLease>[
        _lease(
          ref: 'result_fixture_derived',
          batch: QueryBatch(
            partial: false,
            columns: const <QueryColumn>[
              QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
            ],
            rows: const <List<TypedValue>>[
              <TypedValue>[DecimalValue('1.5')],
            ],
          ),
          omitQueryPlanIdentity: true,
        ),
      ],
      allPagesResolved: true,
    );

    expect(result, isA<EngineSuccess<VisualData>>());
    expect(
      (result as EngineSuccess<VisualData>).value.fields['state'],
      'ready',
    );
  });

  test('rejects page chains whose derived parent lineage changes', () {
    const columns = <QueryColumn>[
      QueryColumn(id: 'amount', name: 'Amount', logicalType: 'integer'),
    ];
    final result = ErrorAwareTabularProjectors.table(
      _spec('table', const <VisualBinding>[
        VisualBinding(role: 'value', columnId: 'amount'),
      ]),
      <ResultPageLease>[
        _lease(
          ref: 'result_fixture_derived_page_1',
          batch: QueryBatch(
            partial: false,
            columns: columns,
            rows: const <List<TypedValue>>[
              <TypedValue>[IntegerValue(1)],
            ],
            continuation: 'derived-cursor-001',
          ),
          omitQueryPlanIdentity: true,
          executionId: 'execution-fixture-derived-01',
        ),
        _lease(
          ref: 'result_fixture_derived_page_2',
          batch: QueryBatch(
            partial: false,
            columns: columns,
            rows: const <List<TypedValue>>[
              <TypedValue>[IntegerValue(2)],
            ],
          ),
          parentResults: <QueryResultRef>[
            QueryResultRef('different_parent_fixture'),
          ],
          omitQueryPlanIdentity: true,
          pageOrdinal: 1,
          executionId: 'execution-fixture-derived-01',
          requestedCursor: 'derived-cursor-001',
        ),
      ],
      allPagesResolved: true,
    );

    expect(result, isA<EngineFailed<VisualData>>());
    expect(
      (result as EngineFailed<VisualData>).failure.code,
      'incompatible_page_lease',
    );
  });

  test(
    'rejects derived page chains with a different transform schema version',
    () {
      const columns = <QueryColumn>[
        QueryColumn(id: 'amount', name: 'Amount', logicalType: 'integer'),
      ];
      final result = ErrorAwareTabularProjectors.table(
        _spec('table', const <VisualBinding>[
          VisualBinding(role: 'value', columnId: 'amount'),
        ]),
        <ResultPageLease>[
          _lease(
            ref: 'result_fixture_schema_page_1',
            batch: QueryBatch(
              partial: false,
              columns: columns,
              rows: const <List<TypedValue>>[
                <TypedValue>[IntegerValue(1)],
              ],
              continuation: 'schema-cursor-001',
            ),
            omitQueryPlanIdentity: true,
            executionId: 'execution-fixture-schema-01',
          ),
          _lease(
            ref: 'result_fixture_schema_page_2',
            batch: QueryBatch(
              partial: false,
              columns: columns,
              rows: const <List<TypedValue>>[
                <TypedValue>[IntegerValue(2)],
              ],
            ),
            omitQueryPlanIdentity: true,
            pageOrdinal: 1,
            executionId: 'execution-fixture-schema-01',
            requestedCursor: 'schema-cursor-001',
            transformSchemaVersion: 3,
          ),
        ],
        allPagesResolved: true,
      );

      expect(result, isA<EngineFailed<VisualData>>());
      expect(
        (result as EngineFailed<VisualData>).failure.code,
        'incompatible_page_lease',
      );
    },
  );

  test('unresolved table paging stays explicitly partial', () {
    final batch = QueryBatch(
      partial: false,
      columns: const <QueryColumn>[
        QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[DecimalValue('1')],
      ],
    );
    final result = ErrorAwareTabularProjectors.table(
      _spec('table', const <VisualBinding>[
        VisualBinding(role: 'value', columnId: 'amount'),
      ]),
      <ResultPageLease>[_lease(ref: 'result_fixture_page_3', batch: batch)],
      allPagesResolved: false,
    );

    expect(result, isA<EngineSuccess<VisualData>>());
    final visual = (result as EngineSuccess<VisualData>).value;
    expect(visual.fields['state'], 'partial');
    expect(visual.fields['complete'], isFalse);
  });

  test(
    'combined table rows remain bounded and capped results stay partial',
    () {
      const columns = <QueryColumn>[
        QueryColumn(id: 'amount', name: 'Amount', logicalType: 'integer'),
      ];
      List<List<TypedValue>> rows(int start) => List<List<TypedValue>>.generate(
        1000,
        (index) => <TypedValue>[IntegerValue(start + index)],
      );
      final result = ErrorAwareTabularProjectors.table(
        _spec('table', const <VisualBinding>[
          VisualBinding(role: 'value', columnId: 'amount'),
        ]),
        <ResultPageLease>[
          _lease(
            ref: 'result_fixture_bound_1',
            batch: QueryBatch(
              partial: false,
              columns: columns,
              rows: rows(0),
              continuation: 'cursor-fixture-bound',
            ),
            executionId: 'execution-fixture-bound-01',
          ),
          _lease(
            ref: 'result_fixture_bound_2',
            batch: QueryBatch(
              partial: false,
              columns: columns,
              rows: rows(1000),
            ),
            pageOrdinal: 1,
            executionId: 'execution-fixture-bound-01',
            requestedCursor: 'cursor-fixture-bound',
          ),
        ],
        allPagesResolved: true,
      );

      expect(result, isA<EngineSuccess<VisualData>>());
      final visual = (result as EngineSuccess<VisualData>).value;
      expect((visual.fields['rows'] as List<List<TypedValue>>).length, 1000);
      expect(visual.fields['wasCapped'], isTrue);
      expect(visual.fields['state'], 'partial');
      expect(visual.fields['complete'], isFalse);
    },
  );

  test('matrix with an error cell is blank partial without derived totals', () {
    final batch = QueryBatch(
      partial: false,
      columns: const <QueryColumn>[
        QueryColumn(id: 'region', name: 'Region', logicalType: 'text'),
        QueryColumn(id: 'period', name: 'Period', logicalType: 'text'),
        QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('North'), TextValue('Q1'), NullValue()],
      ],
    );
    final result = ErrorAwareTabularProjectors.matrix(
      _spec('matrix', const <VisualBinding>[
        VisualBinding(role: 'row', columnId: 'region'),
        VisualBinding(role: 'column', columnId: 'period'),
        VisualBinding(role: 'value', columnId: 'amount'),
      ]),
      <ResultPageLease>[
        _lease(
          ref: 'result_fixture_matrix',
          batch: batch,
          issues: const <ResultCellIssue>[
            ResultCellIssue(
              rowIndex: 0,
              columnId: 'amount',
              code: 'operator.error',
            ),
          ],
        ),
      ],
      allPagesResolved: true,
    );

    expect(result, isA<EngineSuccess<VisualData>>());
    final visual = (result as EngineSuccess<VisualData>).value;
    expect(visual.fields['state'], 'partial');
    expect(visual.fields['complete'], isFalse);
    expect(visual.fields.containsKey('grandTotal'), isFalse);
  });
}
