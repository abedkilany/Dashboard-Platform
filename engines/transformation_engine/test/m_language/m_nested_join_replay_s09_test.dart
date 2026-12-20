// Authored S09 F030 semantic cases; do not run during source-only work.
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'compiled expanded joins preserve inner, left, right and full semantics',
    () async {
      const leftColumns = {'id': 'left-id', 'label': 'left-label-id'};
      const rightColumns = {'rid': 'right-id', 'value': 'right-value-id'};
      final left = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'left-id', name: 'id', logicalType: 'integer'),
          QueryColumn(id: 'left-label-id', name: 'label', logicalType: 'text'),
        ],
        rows: const [
          [IntegerValue(1), TextValue('left-only')],
          [IntegerValue(2), TextValue('matched')],
        ],
      );
      final right = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'right-id', name: 'rid', logicalType: 'decimal'),
          QueryColumn(id: 'right-value-id', name: 'value', logicalType: 'text'),
        ],
        rows: const [
          [DecimalValue('2.0'), TextValue('match')],
          [DecimalValue('3.0'), TextValue('right-only')],
        ],
      );
      const expected = <String, List<List<TypedValue>>>{
        'Inner': [
          [IntegerValue(2), TextValue('matched'), TextValue('match')],
        ],
        'LeftOuter': [
          [IntegerValue(1), TextValue('left-only'), NullValue()],
          [IntegerValue(2), TextValue('matched'), TextValue('match')],
        ],
        'RightOuter': [
          [IntegerValue(2), TextValue('matched'), TextValue('match')],
          [NullValue(), NullValue(), TextValue('right-only')],
        ],
        'FullOuter': [
          [IntegerValue(1), TextValue('left-only'), NullValue()],
          [IntegerValue(2), TextValue('matched'), TextValue('match')],
          [NullValue(), NullValue(), TextValue('right-only')],
        ],
      };

      for (final entry in expected.entries) {
        final source =
            '''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.${entry.key}),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
        in Expanded
      ''';
        final parsed = MParser(sourceNames: const {'Left', 'Right'})
            .parse(source);
        expect(parsed.isSuccess, isTrue, reason: entry.key);
        final compiled = MTransformPlanCompiler(
          columnIdsByName: const {},
          sourceColumnIdsByName: const {
            'Left': leftColumns,
            'Right': rightColumns,
          },
          sourceLogicalTypesByName: const {
            'Left': {'id': 'integer', 'label': 'text'},
            'Right': {'rid': 'decimal', 'value': 'text'},
          },
        ).compile(parsed.query!, revision: 1);
        expect(
          compiled.isSuccess,
          isTrue,
          reason: '${entry.key}: ${compiled.diagnostics}',
        );
        final results =
            await StructuredTransformationEngine.withDefaultHandlers()
                .evaluateStructured(compiled.plan!, {
                  'Left': left,
                  'Right': right,
                }, _context())
                .toList();
        expect(results, hasLength(1), reason: entry.key);
        expect(
          results.single,
          isA<EngineSuccess<QueryBatch>>(),
          reason: entry.key,
        );
        final output = (results.single as EngineSuccess<QueryBatch>).value;
        expect(output.rows, entry.value, reason: entry.key);
      }
    },
  );
}

OperationContext _context() => OperationContext(
  correlationId: 's09-nested-join-semantics',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  sourceScope: const ['source-left', 'source-right'],
  budget: ExecutionBudget(
    maxRows: 100,
    maxBytes: 1024 * 1024,
    timeout: const Duration(seconds: 30),
    maxConcurrency: 1,
  ),
);
