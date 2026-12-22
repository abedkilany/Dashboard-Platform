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

  test(
    'compiled M joins bind NULL keys and preserve duplicate fanout',
    () async {
      const source = '''
      let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.LeftOuter),
          Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
      in Expanded
    ''';
      final parsed = MParser(sourceNames: const {'Left', 'Right'})
          .parse(source);
      final compiled = MTransformPlanCompiler(
        columnIdsByName: const {},
        sourceColumnIdsByName: const {
          'Left': {'id': 'left-id'},
          'Right': {'rid': 'right-id', 'value': 'right-value'},
        },
        sourceLogicalTypesByName: const {
          'Left': {'id': 'integer'},
          'Right': {'rid': 'integer', 'value': 'text'},
        },
      ).compile(parsed.query!, revision: 1);
      expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');

      final left = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'left-id', name: 'id', logicalType: 'integer'),
        ],
        rows: const [
          [NullValue()],
          [IntegerValue(1)],
        ],
      );
      final right = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'right-id', name: 'rid', logicalType: 'integer'),
          QueryColumn(id: 'right-value', name: 'value', logicalType: 'text'),
        ],
        rows: const [
          [NullValue(), TextValue('null-match')],
          [IntegerValue(1), TextValue('first')],
          [IntegerValue(1), TextValue('second')],
        ],
      );
      final result = await StructuredTransformationEngine.withDefaultHandlers()
          .evaluateStructured(compiled.plan!, {
            'Left': left,
            'Right': right,
          }, _context(maxRows: 2000))
          .single;
      expect(result, isA<EngineSuccess<QueryBatch>>());
      expect((result as EngineSuccess<QueryBatch>).value.rows, const [
        [NullValue(), TextValue('null-match')],
        [IntegerValue(1), TextValue('first')],
        [IntegerValue(1), TextValue('second')],
      ]);
    },
  );

  test(
    'compiled M join fails closed at fanout and execution row bounds',
    () async {
      const joinSource = '''
      let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.Inner),
          Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
      in Expanded
    ''';
      final parsed = MParser(sourceNames: const {'Left', 'Right'})
          .parse(joinSource);
      final compiled = MTransformPlanCompiler(
        columnIdsByName: const {},
        sourceColumnIdsByName: const {
          'Left': {'id': 'left-id'},
          'Right': {'rid': 'right-id', 'value': 'right-value'},
        },
        sourceLogicalTypesByName: const {
          'Left': {'id': 'integer'},
          'Right': {'rid': 'integer', 'value': 'text'},
        },
      ).compile(parsed.query!, revision: 1);
      expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');

      final left = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'left-id', name: 'id', logicalType: 'integer'),
        ],
        rows: const [
          [IntegerValue(1)],
        ],
      );
      final right = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'right-id', name: 'rid', logicalType: 'integer'),
          QueryColumn(id: 'right-value', name: 'value', logicalType: 'text'),
        ],
        rows: [
          for (var index = 0; index < 1001; index++)
            [IntegerValue(1), TextValue('duplicate-$index')],
        ],
      );
      final fanout = await StructuredTransformationEngine.withDefaultHandlers()
          .evaluateStructured(compiled.plan!, {
            'Left': left,
            'Right': right,
          }, _context(maxRows: 2000))
          .single;
      expect(fanout, isA<EngineFailed<QueryBatch>>());
      expect(
        (fanout as EngineFailed<QueryBatch>).failure.code,
        'D04_JOIN_FANOUT_LIMIT',
      );

      const fullJoinSource = '''
      let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.FullOuter),
          Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
      in Expanded
    ''';
      final fullParsed = MParser(sourceNames: const {'Left', 'Right'})
          .parse(fullJoinSource);
      final fullCompiled = MTransformPlanCompiler(
        columnIdsByName: const {},
        sourceColumnIdsByName: const {
          'Left': {'id': 'left-id'},
          'Right': {'rid': 'right-id', 'value': 'right-value'},
        },
        sourceLogicalTypesByName: const {
          'Left': {'id': 'integer'},
          'Right': {'rid': 'integer', 'value': 'text'},
        },
      ).compile(fullParsed.query!, revision: 1);
      expect(
        fullCompiled.isSuccess,
        isTrue,
        reason: '${fullCompiled.diagnostics}',
      );
      final leftRows = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'left-id', name: 'id', logicalType: 'integer'),
        ],
        rows: const [
          [IntegerValue(1)],
        ],
      );
      final rightRows = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'right-id', name: 'rid', logicalType: 'integer'),
          QueryColumn(id: 'right-value', name: 'value', logicalType: 'text'),
        ],
        rows: const [
          [IntegerValue(2), TextValue('unmatched-right')],
        ],
      );
      final bounded = await StructuredTransformationEngine.withDefaultHandlers()
          .evaluateStructured(fullCompiled.plan!, {
            'Left': leftRows,
            'Right': rightRows,
          }, _context(maxRows: 1))
          .single;
      expect(bounded, isA<EngineFailed<QueryBatch>>());
      expect(
        (bounded as EngineFailed<QueryBatch>).failure.code,
        'D04_JOIN_ROW_LIMIT',
      );
    },
  );
}

OperationContext _context({int maxRows = 100}) => OperationContext(
  correlationId: 's09-nested-join-semantics',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  sourceScope: const ['source-left', 'source-right'],
  budget: ExecutionBudget(
    maxRows: maxRows,
    maxBytes: 1024 * 1024,
    timeout: const Duration(seconds: 30),
    maxConcurrency: 1,
  ),
);
