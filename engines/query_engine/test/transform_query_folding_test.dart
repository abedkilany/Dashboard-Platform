import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/transform_query_folding.dart';
import 'package:test/test.dart';

void main() {
  final schema = SchemaSnapshot(
    schemaVersion: 2,
    sourceId: 'source-1',
    databaseId: 'database-1',
    revision: 4,
    fingerprint: 'fingerprint-4',
    visibility: SchemaVisibility.complete,
    tables: <SchemaTable>[
      SchemaTable(
        id: 'table-1',
        physicalName: 'Orders',
        objectKind: SchemaObjectKind.table,
        columns: const <SchemaColumn>[
          SchemaColumn(
            id: 'column-id',
            physicalName: 'Id',
            logicalType: 'integer',
            nullable: false,
          ),
          SchemaColumn(
            id: 'column-total',
            physicalName: 'Total',
            logicalType: 'decimal',
            nullable: true,
          ),
        ],
      ),
    ],
    columns: const <SchemaColumn>[],
    keys: const <SchemaKey>[],
  );
  final context = OperationContext(
    correlationId: 'request-1',
    cancellation: CancellationToken(),
    deadline: DateTime.utc(2030),
    principalId: 'principal-1',
    sourceScope: const <String>['source-1'],
    budget: const ExecutionBudget(
      maxRows: 50,
      maxBytes: 10000,
      timeout: Duration(seconds: 2),
      maxConcurrency: 1,
    ),
    modelRevision: 9,
  );

  test('folds a bounded same-source column projection', () {
    final plan = TransformPlan(
      schemaVersion: 2,
      revision: 3,
      declaredInputs: const <String>['source-1'],
      steps: <TransformStep>[
        TransformStep.structured(
          id: 'step-1',
          operator: 'selectColumns',
          inputRefs: const <TransformInputRef>[
            TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
          ],
          structuredArgs: <String, TransformArgument>{
            'columnIds': ListTransformArgument(<TransformArgument>[
              const ScalarTransformArgument(TextValue('column-total')),
            ]),
          },
        ),
      ],
    );

    final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
      'source-1': schema,
    }, context);
    expect(result, isA<EngineSuccess<QueryPlan>>());
    final query = (result as EngineSuccess<QueryPlan>).value;
    expect(query.sourceScopes, <String>['source-1']);
    expect(query.projection, <String>['column-total']);
    expect(query.limit, 50);
    expect(query.revision, 9);
    expect(query.ast.schemaVersion, 2);
    expect(query.ast.fields, containsPair('op', 'project'));
    expect(query.ast.fields['input'], containsPair('tableId', 'table-1'));
  });

  test('binds a stable table alias to the exact provider source schema', () {
    final plan = TransformPlan(
      schemaVersion: 2,
      revision: 3,
      declaredInputs: const <String>['table-1'],
      steps: <TransformStep>[
        TransformStep.structured(
          id: 'step-1',
          operator: 'selectColumns',
          inputRefs: const <TransformInputRef>[
            TransformInputRef(kind: TransformInputKind.source, id: 'table-1'),
          ],
          structuredArgs: <String, TransformArgument>{
            'columnIds': ListTransformArgument(<TransformArgument>[
              const ScalarTransformArgument(TextValue('column-id')),
            ]),
          },
        ),
      ],
    );

    final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
      'table-1': schema,
    }, context);
    expect(result, isA<EngineSuccess<QueryPlan>>());
    final query = (result as EngineSuccess<QueryPlan>).value;
    expect(query.sourceScopes, const <String>['source-1']);
    expect(query.projection, const <String>['column-id']);
  });

  test('returns typed unsupported failure for nonfoldable operators', () {
    final plan = TransformPlan(
      schemaVersion: 2,
      revision: 3,
      declaredInputs: const <String>['source-1'],
      steps: <TransformStep>[
        TransformStep.structured(
          id: 'step-1',
          operator: 'convertTypes',
          inputRefs: const <TransformInputRef>[
            TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
          ],
          structuredArgs: const <String, TransformArgument>{},
        ),
      ],
    );

    final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
      'source-1': schema,
    }, context);
    expect(result, isA<EngineFailed<QueryPlan>>());
    expect(
      (result as EngineFailed<QueryPlan>).failure.code,
      'folding.unsupportedSemantics',
    );
  });

  test('pushes a bounded integer predicate with a bound parameter', () {
    final plan = TransformPlan(
      schemaVersion: 2,
      revision: 3,
      declaredInputs: const <String>['source-1'],
      steps: <TransformStep>[
        TransformStep.structured(
          id: 'step-filter',
          operator: 'filterRows',
          inputRefs: const <TransformInputRef>[
            TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
          ],
          structuredArgs: <String, TransformArgument>{
            'predicate': RecordTransformArgument({
              'op': const ScalarTransformArgument(TextValue('gte')),
              'columnId': const ScalarTransformArgument(TextValue('column-id')),
              'value': const ScalarTransformArgument(IntegerValue(12)),
            }),
          },
        ),
      ],
    );

    final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
      'source-1': schema,
    }, context);
    expect(result, isA<EngineSuccess<QueryPlan>>());
    final query = (result as EngineSuccess<QueryPlan>).value;
    expect(query.ast.fields['op'], 'filter');
    expect(query.ast.fields['predicate'], {
      'op': 'gte',
      'columnId': 'column-id',
      'parameter': 'fold.0',
    });
    expect(query.parameterValues, [
      const QueryParameter(name: 'fold.0', value: IntegerValue(12)),
    ]);
  });

  test('pushes explicit null checks without introducing parameters', () {
    final plan = TransformPlan(
      schemaVersion: 2,
      revision: 3,
      declaredInputs: const <String>['source-1'],
      steps: <TransformStep>[
        TransformStep.structured(
          id: 'step-filter',
          operator: 'filterRows',
          inputRefs: const <TransformInputRef>[
            TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
          ],
          structuredArgs: <String, TransformArgument>{
            'predicate': RecordTransformArgument({
              'op': const ScalarTransformArgument(TextValue('isNull')),
              'columnId': const ScalarTransformArgument(
                TextValue('column-total'),
              ),
            }),
          },
        ),
      ],
    );

    final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
      'source-1': schema,
    }, context);
    expect(result, isA<EngineSuccess<QueryPlan>>());
    final query = (result as EngineSuccess<QueryPlan>).value;
    expect(query.ast.fields['predicate'], {
      'op': 'isNull',
      'columnId': 'column-total',
    });
    expect(query.parameterValues, isEmpty);
  });

  test(
    'folds a bounded global count aggregate with matching NULL semantics',
    () {
      final plan = _globalGroupPlan(<TransformArgument>[
        _aggregate('countRows', 'rows-count', 'integer', null),
        _aggregate('countValues', 'total-count', 'integer', 'column-total'),
        _aggregate('min', 'minimum-id', 'integer', 'column-id'),
        _aggregate('max', 'maximum-id', 'integer', 'column-id'),
      ]);
      final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
        'source-1': schema,
      }, context);

      expect(result, isA<EngineSuccess<QueryPlan>>());
      final query = (result as EngineSuccess<QueryPlan>).value;
      expect(query.limit, 1);
      expect(query.projection, <String>[
        'rows-count',
        'total-count',
        'minimum-id',
        'maximum-id',
      ]);
      expect(query.ast.fields, containsPair('op', 'aggregate'));
      expect(query.ast.fields['groups'], isEmpty);
      expect(query.ast.fields['measures'], <Map<String, Object?>>[
        <String, Object?>{'fn': 'countRows', 'alias': 'rows-count'},
        <String, Object?>{
          'fn': 'count',
          'columnId': 'column-total',
          'alias': 'total-count',
        },
        <String, Object?>{
          'fn': 'min',
          'columnId': 'column-id',
          'alias': 'minimum-id',
        },
        <String, Object?>{
          'fn': 'max',
          'columnId': 'column-id',
          'alias': 'maximum-id',
        },
      ]);
    },
  );

  test('folds bounded integer-key groups with an overflow sentinel', () {
    final grouped = _globalGroupPlan(
      <TransformArgument>[
        _aggregate('countRows', 'rows-count', 'integer', null),
      ],
      keys: const <String>['column-id'],
      maxGroups: 10,
    );
    final sum = _globalGroupPlan(<TransformArgument>[
      _aggregate('sum', 'sum-total', 'decimal', 'column-total'),
    ]);

    final groupedResult = foldTransformPlan(grouped, <String, SchemaSnapshot>{
      'source-1': schema,
    }, context);
    expect(groupedResult, isA<EngineSuccess<QueryPlan>>());
    final folded = (groupedResult as EngineSuccess<QueryPlan>).value;
    expect(folded.limit, 11);
    expect(folded.projection, <String>['column-id', 'rows-count']);
    expect(folded.ast.fields, containsPair('op', 'aggregate'));
    expect(folded.ast.fields['groups'], <String>['column-id']);
    expect(folded.ast.fields['maxGroups'], 10);

    final overBudgetGroups = _globalGroupPlan(
      <TransformArgument>[
        _aggregate('countRows', 'rows-count', 'integer', null),
      ],
      keys: const <String>['column-id'],
      maxGroups: 50,
    );
    final overBudgetResult = foldTransformPlan(
      overBudgetGroups,
      <String, SchemaSnapshot>{'source-1': schema},
      context,
    );
    expect(overBudgetResult, isA<EngineFailed<QueryPlan>>());
    expect(
      (overBudgetResult as EngineFailed<QueryPlan>).failure.code,
      'folding.groupLimitExceedsPageBudget',
    );

    final sumResult = foldTransformPlan(sum, <String, SchemaSnapshot>{
      'source-1': schema,
    }, context);
    expect(sumResult, isA<EngineFailed<QueryPlan>>());
    expect(
      (sumResult as EngineFailed<QueryPlan>).failure.code,
      'folding.decimalSumPrecisionScaleUnavailable',
    );

    final integerSum = _globalGroupPlan(<TransformArgument>[
      _aggregate('sum', 'sum-ids', 'integer', 'column-id'),
    ]);
    final integerSumResult = foldTransformPlan(
      integerSum,
      <String, SchemaSnapshot>{'source-1': schema},
      context,
    );
    expect(integerSumResult, isA<EngineFailed<QueryPlan>>());
    expect(
      (integerSumResult as EngineFailed<QueryPlan>).failure.code,
      'folding.integerSumProviderWidthUnavailable',
    );
  });

  test('keeps non-integer and invalid-reference filters local', () {
    for (final predicate in <Map<String, TransformArgument>>[
      {
        'op': const ScalarTransformArgument(TextValue('eq')),
        'columnId': const ScalarTransformArgument(TextValue('column-total')),
        'value': const ScalarTransformArgument(DecimalValue('12.5')),
      },
      {
        'op': const ScalarTransformArgument(TextValue('eq')),
        'columnId': const ScalarTransformArgument(TextValue('unknown')),
        'value': const ScalarTransformArgument(IntegerValue(12)),
      },
      {
        'op': const ScalarTransformArgument(TextValue('eq')),
        'columnId': const ScalarTransformArgument(TextValue('column-total')),
        'value': const ScalarTransformArgument(IntegerValue(12)),
      },
    ]) {
      final plan = TransformPlan(
        schemaVersion: 2,
        revision: 3,
        declaredInputs: const <String>['source-1'],
        steps: <TransformStep>[
          TransformStep.structured(
            id: 'step-filter',
            operator: 'filterRows',
            inputRefs: const <TransformInputRef>[
              TransformInputRef(
                kind: TransformInputKind.source,
                id: 'source-1',
              ),
            ],
            structuredArgs: <String, TransformArgument>{
              'predicate': RecordTransformArgument(predicate),
            },
          ),
        ],
      );

      final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
        'source-1': schema,
      }, context);
      expect(result, isA<EngineFailed<QueryPlan>>());
      expect(
        (result as EngineFailed<QueryPlan>).failure.code,
        'folding.unsupportedSemantics',
      );
    }
  });

  test('flattens repeated projections into one canonical project node', () {
    final steps = <TransformStep>[];
    for (var index = 0; index < 40; index++) {
      steps.add(
        TransformStep.structured(
          id: 'step-$index',
          operator: 'selectColumns',
          inputRefs: <TransformInputRef>[
            TransformInputRef(
              kind: index == 0
                  ? TransformInputKind.source
                  : TransformInputKind.step,
              id: index == 0 ? 'source-1' : 'step-${index - 1}',
            ),
          ],
          structuredArgs: <String, TransformArgument>{
            'columnIds': ListTransformArgument(<TransformArgument>[
              const ScalarTransformArgument(TextValue('column-total')),
            ]),
          },
        ),
      );
    }
    final plan = TransformPlan(
      schemaVersion: 2,
      revision: 3,
      declaredInputs: const <String>['source-1'],
      steps: steps,
    );

    final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
      'source-1': schema,
    }, context);
    expect(result, isA<EngineSuccess<QueryPlan>>());
    final query = (result as EngineSuccess<QueryPlan>).value;
    final project = query.ast.fields;
    expect(project['op'], 'project');
    expect(project['columns'], <String>['column-total']);
    expect(project['input'], containsPair('op', 'scan'));
  });

  test('rejects multi-source input instead of creating a composite query', () {
    final plan = TransformPlan(
      schemaVersion: 2,
      revision: 3,
      declaredInputs: const <String>['source-1', 'source-2'],
      steps: const <TransformStep>[],
    );
    final result = foldTransformPlan(plan, <String, SchemaSnapshot>{
      'source-1': schema,
      'source-2': schema,
    }, context);
    expect(result, isA<EngineFailed<QueryPlan>>());
    expect(
      (result as EngineFailed<QueryPlan>).failure.code,
      'folding.unsupportedPlan',
    );
  });
}

TransformPlan _globalGroupPlan(
  List<TransformArgument> aggregates, {
  List<String> keys = const <String>[],
  int maxGroups = 100,
}) => TransformPlan(
  schemaVersion: 2,
  revision: 3,
  declaredInputs: const <String>['source-1'],
  steps: <TransformStep>[
    TransformStep.structured(
      id: 'step-group',
      operator: 'group',
      inputRefs: const <TransformInputRef>[
        TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
      ],
      structuredArgs: <String, TransformArgument>{
        'keyColumnIds': ListTransformArgument(<TransformArgument>[
          for (final key in keys) ScalarTransformArgument(TextValue(key)),
        ]),
        'aggregates': ListTransformArgument(aggregates),
        'maxGroups': ScalarTransformArgument(IntegerValue(maxGroups)),
      },
    ),
  ],
);

RecordTransformArgument _aggregate(
  String operation,
  String outputId,
  String outputType,
  String? sourceColumnId,
) => RecordTransformArgument(<String, TransformArgument>{
  'output': RecordTransformArgument(<String, TransformArgument>{
    'id': ScalarTransformArgument(TextValue(outputId)),
    'name': ScalarTransformArgument(TextValue(outputId)),
    'logicalType': ScalarTransformArgument(TextValue(outputType)),
    'nullable': const ScalarTransformArgument(BooleanValue(true)),
  }),
  'operation': ScalarTransformArgument(TextValue(operation)),
  'sourceColumnId': ScalarTransformArgument(
    sourceColumnId == null ? const NullValue() : TextValue(sourceColumnId),
  ),
});
