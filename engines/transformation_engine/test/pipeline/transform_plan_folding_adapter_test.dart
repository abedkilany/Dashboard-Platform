import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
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

    test('folding rejects operators beyond the public projection contract before delegation', () async {
      final plans = <String, Map<String, TransformArgument>>{
        'renameColumns': {
          'renames': RecordTransformArgument({
            'amount': const ScalarTransformArgument(TextValue('Total')),
          }),
        },
        'filterRows': {
          'predicate': RecordTransformArgument({
            'op': const ScalarTransformArgument(TextValue('isNull')),
            'columnId': const ScalarTransformArgument(TextValue('amount')),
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
