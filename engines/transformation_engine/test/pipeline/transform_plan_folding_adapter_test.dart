import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:dashboard_transformation_engine/src/pipeline/transform_plan_folding_adapter.dart';
import 'package:test/test.dart';

import 'pipeline_plan_test_support.dart';

void main() {
  group('TransformPlanFoldingAdapter', () {
    test('folding adapter returns unavailable without a D03 binding', () async {
      final adapter = TransformPlanFoldingAdapter(
        engine: StructuredTransformationEngine(handlers: const {}),
      );
      final result = await adapter.foldStructured(singleSelectPlan(), {
        'Source': SchemaSnapshot(
          sourceId: 'source',
          databaseId: 'database',
          tables: const [],
          columns: const [],
          keys: const [],
          revision: 1,
          fingerprint: 'schema-v1',
        ),
      }, _context());

      expect(result, isA<EngineFailed<QueryPlan>>());
      expect(
        (result as EngineFailed<QueryPlan>).failure.code,
        'transform.foldingUnavailable',
      );
    });

    test(
      'folding adapter refuses local-only profile plans before delegation',
      () async {
        var delegated = false;
        final engine = StructuredTransformationEngine(
          handlers: const {},
          foldPlan: (plan, schemas, context) {
            delegated = true;
            return const EngineResult<QueryPlan>.failure(
              EngineFailure(
                code: 'test.unexpectedFold',
                message: 'Unexpected fold.',
              ),
            );
          },
        );
        final plan = TransformPlan(
          schemaVersion: 2,
          revision: 0,
          declaredInputs: const ['Source'],
          steps: [
            TransformStep.structured(
              id: 'profiled',
              operator: 'profile',
              structuredArgs: {
                'columnIds': ListTransformArgument([
                  const ScalarTransformArgument(TextValue('amount')),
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
        );

        final result = await TransformPlanFoldingAdapter(engine: engine)
            .foldStructured(plan, {
              'Source': SchemaSnapshot(
                sourceId: 'source',
                databaseId: 'database',
                tables: const [],
                columns: const [],
                keys: const [],
                revision: 1,
                fingerprint: 'schema-v1',
              ),
            }, _context());

        expect(result, isA<EngineFailed<QueryPlan>>());
        expect(
          (result as EngineFailed<QueryPlan>).failure.code,
          'transform.foldingUnsupported',
        );
        expect(delegated, isFalse);
      },
    );

    test('folding forwards filterRows to its typed query delegate', () async {
      var delegatedPlan = <TransformStep>[];
      final expected = QueryPlan(
        sourceScopes: const ['Source'],
        ast: RelationalQueryAst(schemaVersion: 2, fields: const {'op': 'scan'}),
        parameterValues: const [],
        projection: const [],
        filters: const [],
        aggregates: const [],
        order: const [],
        limit: 100,
        securityScope: const SecurityScope(principalId: 'principal'),
        revision: 0,
      );
      final adapter = TransformPlanFoldingAdapter(
        engine: StructuredTransformationEngine(
          handlers: const {},
          foldPlan: (plan, schemas, context) {
            delegatedPlan = plan.steps;
            return EngineResult<QueryPlan>.success(expected);
          },
        ),
      );
      final filter = TransformStep.structured(
        id: 'filtered',
        operator: 'filterRows',
        structuredArgs: {
          'predicate': RecordTransformArgument({
            'op': const ScalarTransformArgument(TextValue('eq')),
            'columnId': const ScalarTransformArgument(TextValue('amount')),
            'value': const ScalarTransformArgument(IntegerValue(3)),
          }),
        },
        inputRefs: const [
          TransformInputRef(kind: TransformInputKind.source, id: 'Source'),
        ],
      );
      final result = await adapter.foldStructured(
        TransformPlan(
          schemaVersion: 2,
          revision: 0,
          declaredInputs: const ['Source'],
          steps: [filter],
        ),
        {'Source': _foldSchema()},
        _context(),
      );

      expect(result, isA<EngineSuccess<QueryPlan>>());
      expect(delegatedPlan.single, same(filter));
    });

    test('folding forwards global group to its typed query delegate', () async {
      var delegatedPlan = <TransformStep>[];
      final expected = QueryPlan(
        sourceScopes: const ['Source'],
        ast: RelationalQueryAst(schemaVersion: 2, fields: const {'op': 'scan'}),
        parameterValues: const [],
        projection: const [],
        filters: const [],
        aggregates: const [],
        order: const [],
        limit: 1,
        securityScope: const SecurityScope(principalId: 'principal'),
        revision: 0,
      );
      final adapter = TransformPlanFoldingAdapter(
        engine: StructuredTransformationEngine(
          handlers: const {},
          foldPlan: (plan, schemas, context) {
            delegatedPlan = plan.steps;
            return EngineResult<QueryPlan>.success(expected);
          },
        ),
      );
      final group = TransformStep.structured(
        id: 'global-count',
        operator: 'group',
        structuredArgs: {
          'keyColumnIds': ListTransformArgument(const []),
          'aggregates': ListTransformArgument([
            RecordTransformArgument({
              'output': RecordTransformArgument({
                'id': const ScalarTransformArgument(TextValue('row-count')),
                'name': const ScalarTransformArgument(TextValue('Row count')),
                'logicalType': const ScalarTransformArgument(
                  TextValue('integer'),
                ),
                'nullable': const ScalarTransformArgument(BooleanValue(false)),
              }),
              'operation': const ScalarTransformArgument(
                TextValue('countRows'),
              ),
              'sourceColumnId': const ScalarTransformArgument(NullValue()),
            }),
          ]),
          'maxGroups': const ScalarTransformArgument(IntegerValue(1)),
        },
        inputRefs: const [
          TransformInputRef(kind: TransformInputKind.source, id: 'Source'),
        ],
      );
      final result = await adapter.foldStructured(
        TransformPlan(
          schemaVersion: 2,
          revision: 0,
          declaredInputs: const ['Source'],
          steps: [group],
        ),
        {'Source': _foldSchema()},
        _context(),
      );

      expect(result, isA<EngineSuccess<QueryPlan>>());
      expect(delegatedPlan.single, same(group));
    });

    test(
      'folding forwards unsupported filter shapes for typed delegate rejection',
      () async {
        var delegated = false;
        final adapter = TransformPlanFoldingAdapter(
          engine: StructuredTransformationEngine(
            handlers: const {},
            foldPlan: (plan, schemas, context) {
              delegated = true;
              return const EngineResult<QueryPlan>.failure(
                EngineFailure(
                  code: 'folding.unsupportedSemantics',
                  message: 'Transformation cannot be folded safely.',
                ),
              );
            },
          ),
        );
        final result = await adapter.foldStructured(
          TransformPlan(
            schemaVersion: 2,
            revision: 0,
            declaredInputs: const ['Source'],
            steps: [
              TransformStep.structured(
                id: 'compound-filter',
                operator: 'filterRows',
                structuredArgs: {
                  'predicate': RecordTransformArgument({
                    'op': const ScalarTransformArgument(TextValue('and')),
                    'left': RecordTransformArgument({
                      'op': const ScalarTransformArgument(TextValue('eq')),
                      'columnId': const ScalarTransformArgument(
                        TextValue('amount'),
                      ),
                      'value': const ScalarTransformArgument(IntegerValue(1)),
                    }),
                    'right': RecordTransformArgument({
                      'op': const ScalarTransformArgument(TextValue('eq')),
                      'columnId': const ScalarTransformArgument(
                        TextValue('amount'),
                      ),
                      'value': const ScalarTransformArgument(IntegerValue(2)),
                    }),
                  }),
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
          {'Source': _foldSchema()},
          _context(),
        );

        expect(result, isA<EngineFailed<QueryPlan>>());
        expect(
          (result as EngineFailed<QueryPlan>).failure.code,
          'folding.unsupportedSemantics',
        );
        expect(delegated, isTrue);
      },
    );

    test('folding rejects operators outside the public fold contract before delegation', () async {
      final plans = <String, Map<String, TransformArgument>>{
        'renameColumns': {
          'renames': RecordTransformArgument({
            'amount': const ScalarTransformArgument(TextValue('Total')),
          }),
        },
        'sortRows': {
          'keys': ListTransformArgument([
            RecordTransformArgument({
              'columnId': const ScalarTransformArgument(TextValue('amount')),
              'ascending': const ScalarTransformArgument(BooleanValue(true)),
              'nullsFirst': const ScalarTransformArgument(BooleanValue(true)),
            }),
          ]),
        },
        'distinctRows': {
          'keyColumnIds': ListTransformArgument([
            const ScalarTransformArgument(TextValue('amount')),
          ]),
        },
        'profile': {
          'columnIds': ListTransformArgument([
            const ScalarTransformArgument(TextValue('amount')),
          ]),
        },
      };
      var delegated = false;
      final adapter = TransformPlanFoldingAdapter(
        engine: StructuredTransformationEngine(
          handlers: const {},
          foldPlan: (plan, schemas, context) {
            delegated = true;
            return const EngineResult<QueryPlan>.failure(
              EngineFailure(
                code: 'test.unexpectedFold',
                message: 'Unexpected fold.',
              ),
            );
          },
        ),
      );
      final schema = SchemaSnapshot(
        sourceId: 'source',
        databaseId: 'database',
        tables: const [],
        columns: const [],
        keys: const [],
        revision: 1,
        fingerprint: 'schema-v1',
      );

      for (final entry in plans.entries) {
        delegated = false;
        final result = await adapter.foldStructured(
          TransformPlan(
            schemaVersion: 2,
            revision: 0,
            declaredInputs: const ['Source'],
            steps: [
              TransformStep.structured(
                id: entry.key,
                operator: entry.key,
                structuredArgs: entry.value,
                inputRefs: const [
                  TransformInputRef(
                    kind: TransformInputKind.source,
                    id: 'Source',
                  ),
                ],
              ),
            ],
          ),
          {'Source': schema},
          _context(),
        );

        expect(result, isA<EngineFailed<QueryPlan>>(), reason: entry.key);
        expect(
          (result as EngineFailed<QueryPlan>).failure.code,
          'transform.foldingUnsupported',
          reason: entry.key,
        );
        expect(delegated, isFalse, reason: entry.key);
      }
    });
  });
}

SchemaSnapshot _foldSchema() => SchemaSnapshot(
  schemaVersion: 2,
  sourceId: 'Source',
  databaseId: 'database',
  tables: const [],
  columns: const [],
  keys: const [],
  revision: 1,
  fingerprint: 'schema-v1',
);

OperationContext _context() => OperationContext(
  correlationId: 'fold-adapter-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  modelRevision: 0,
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: 1024 * 1024,
    timeout: Duration(seconds: 20),
    maxConcurrency: 1,
  ),
);
