import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

import 'm_nested_join_test_support.dart';

void main() {
  group('M NestedJoin expansion compiler', () {
    test(
      'lowers named inputs and immediate expansion to bounded flat steps',
      () {
        const source = '''
        let L = Left, R = Right,
            Joined = Table.NestedJoin(L, {"id"}, R, {"rid"}, "Matches", JoinKind.LeftOuter),
            Expanded = Table.ExpandTableColumn(Joined, "Matches", {"extra", "value"}, {"note", "v"})
        in Expanded
      ''';
        final result = compileNestedJoinSource(source);

        expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
        expect(result.plan!.declaredInputs, ['Left', 'Right']);
        final steps = result.plan!.steps;
        expect(steps.map((step) => step.operator), [
          'nestedJoin',
          'selectColumns',
          'renameColumns',
        ]);
        final join = steps[0];
        expect(join.id, 'Joined');
        expect(join.inputRefs.map((ref) => ref.id), ['Left', 'Right']);
        expect(
          (join.structuredArgs['leftKeyIds'] as ListTransformArgument).values
              .map((value) => (value as ScalarTransformArgument).value),
          const [TextValue('left-id')],
        );
        expect(
          (join.structuredArgs['rightKeyIds'] as ListTransformArgument).values
              .map((value) => (value as ScalarTransformArgument).value),
          const [TextValue('right-id')],
        );
        expect(
          (join.structuredArgs['kind'] as ScalarTransformArgument).value,
          const TextValue('left'),
        );
        expect(
          (join.structuredArgs['maxFanoutPerLeftRow']
                  as ScalarTransformArgument)
              .value,
          const IntegerValue(1000),
        );
        expect(
          (join.structuredArgs['nullsEqual'] as ScalarTransformArgument).value,
          const BooleanValue(true),
        );

        final selected =
            steps[1].structuredArgs['columnIds']! as ListTransformArgument;
        expect(
          selected.values.map(
            (value) => (value as ScalarTransformArgument).value,
          ),
          const [
            TextValue('left-id'),
            TextValue('left-label-id'),
            TextValue('join:right:right-extra-id'),
            TextValue('join:right:right-value-id'),
          ],
        );
        final renames =
            steps[2].structuredArgs['renames']! as RecordTransformArgument;
        expect(renames.fields.keys, [
          'join:right:right-extra-id',
          'join:right:right-value-id',
        ]);
        expect(
          renames.fields.values.map(
            (value) => (value as ScalarTransformArgument).value,
          ),
          const [TextValue('note'), TextValue('v')],
        );
      },
    );

    test('supports explicit inner join with default expansion names', () {
      const source = '''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.Inner),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
        in Expanded
      ''';
      final result = compileNestedJoinSource(source);

      expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
      expect(
        (result.plan!.steps.first.structuredArgs['kind']
                as ScalarTransformArgument)
            .value,
        const TextValue('inner'),
      );
      final renames =
          result.plan!.steps.last.structuredArgs['renames']!
              as RecordTransformArgument;
      expect(
        renames.fields.values.single,
        const ScalarTransformArgument(TextValue('value')),
      );
    });

    test('lowers right and full outer joins', () {
      for (final (suffix, kind) in [
        ('RightOuter', 'right'),
        ('FullOuter', 'full'),
      ]) {
        final result = compileNestedJoinSource('''
          let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.$suffix),
              Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
          in Expanded
        ''');
        expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
        final argument =
            result.plan!.steps.first.structuredArgs['kind']
                as ScalarTransformArgument;
        expect((argument.value as TextValue).value, kind);
      }
    });

    test('defaults to Source input and left outer join kind', () {
      final parsed = MParser().parse('''
        let Joined = Table.NestedJoin(Source, {"id"}, Source, {"id"}, "J"),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"label"}, {"label2"})
        in Expanded
      ''');
      final compiler = MTransformPlanCompiler(
        columnIdsByName: const {'id': 'id-id', 'label': 'label-id'},
        sourceLogicalTypesByName: const {
          'Source': {'id': 'integer', 'label': 'text'},
        },
      );
      final result = compiler.compile(parsed.query!, revision: 0);

      expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
      expect(result.plan!.declaredInputs, ['Source']);
      expect(
        (result.plan!.steps.first.structuredArgs['kind']
                as ScalarTransformArgument)
            .value,
        const TextValue('left'),
      );
    });
  });
}
