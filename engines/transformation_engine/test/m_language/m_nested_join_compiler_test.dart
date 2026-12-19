import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

const _leftColumns = {
  'id': 'left-id',
  'label': 'left-label-id',
};
const _rightColumns = {
  'rid': 'right-id',
  'value': 'right-value-id',
  'extra': 'right-extra-id',
};
const _leftTypes = {'id': 'integer', 'label': 'text'};
const _rightTypes = {'rid': 'decimal', 'value': 'text', 'extra': 'text'};

MPlanCompilationResult _compile(
  String source, {
  Set<String> sourceNames = const {'Left', 'Right'},
}) {
  final parsed = MParser(sourceNames: sourceNames).parse(source);
  if (!parsed.isSuccess) {
    throw StateError('Invalid M source fixture: ${parsed.diagnostics}');
  }
  return MTransformPlanCompiler(
    columnIdsByName: const {},
    sourceColumnIdsByName: const {
      'Left': _leftColumns,
      'Right': _rightColumns,
      'Unused': {'unused': 'unused-id'},
    },
    sourceLogicalTypesByName: const {
      'Left': _leftTypes,
      'Right': _rightTypes,
      'Unused': {'unused': 'text'},
    },
  ).compile(parsed.query!, revision: 3);
}

void main() {
  group('M NestedJoin expansion compiler', () {
    test('lowers named inputs and immediate expansion to bounded flat steps', () {
      const source = '''
        let L = Left, R = Right,
            Joined = Table.NestedJoin(L, {"id"}, R, {"rid"}, "Matches", JoinKind.LeftOuter),
            Expanded = Table.ExpandTableColumn(Joined, "Matches", {"extra", "value"}, {"note", "v"})
        in Expanded
      ''';
      final result = _compile(source);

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
        (join.structuredArgs['maxFanoutPerLeftRow'] as ScalarTransformArgument)
            .value,
        const IntegerValue(1000),
      );
      expect(
        (join.structuredArgs['nullsEqual'] as ScalarTransformArgument).value,
        const BooleanValue(true),
      );

      final selected = steps[1].structuredArgs['columnIds']!
          as ListTransformArgument;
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
      final renames = steps[2].structuredArgs['renames']!
          as RecordTransformArgument;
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
    });

    test('supports explicit inner join with default expansion names', () {
      const source = '''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.Inner),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
        in Expanded
      ''';
      final result = _compile(source);

      expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
      expect(
        (result.plan!.steps.first.structuredArgs['kind']
                as ScalarTransformArgument)
            .value,
        const TextValue('inner'),
      );
      final renames = result.plan!.steps.last.structuredArgs['renames']!
          as RecordTransformArgument;
      expect(
        renames.fields.values.single,
        const ScalarTransformArgument(TextValue('value')),
      );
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

    test('rejects unexpanded and escaped nested values at their source spans', () {
      const unexpanded =
          'let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J") in Joined';
      final first = _compile(unexpanded);
      expect(first.isSuccess, isFalse);
      expect(first.diagnostics.single.code,
          'm.compileNestedJoinMustBeExpandedImmediately');
      expect(first.diagnostics.single.span.startOffset,
          unexpanded.indexOf('Table.NestedJoin'));

      const escaped = '''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
        in Joined
      ''';
      final second = _compile(escaped);
      expect(second.isSuccess, isFalse);
      expect(second.diagnostics.single.code, 'm.compileJoinExpansionMustBeFinal');

      const trailing = '''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"}),
            Filtered = Table.SelectRows(Expanded, each [label] = "x")
        in Filtered
      ''';
      final third = _compile(trailing);
      expect(third.isSuccess, isFalse);
      expect(third.diagnostics.single.code, 'm.compileJoinExpansionMustBeFinal');
    });

    test('rejects unsupported join kinds and comparer shapes', () {
      for (final tail in [
        'JoinKind.FullOuter',
        'JoinKind.RightOuter',
      ]) {
        final source = '''
          let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", $tail),
              Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
          in Expanded
        ''';
        final result = _compile(source);
        expect(result.isSuccess, isFalse);
        expect(result.diagnostics.single.code,
            'm.compileNestedJoinKindUnsupported');
      }
      const comparer = '''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.Inner, {Comparer.Ordinal}),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
        in Expanded
      ''';
      expect(_compile(comparer).diagnostics.single.code,
          'm.compileNestedJoinShapeUnsupported');
    });

    test('rejects duplicate or missing join and expansion columns', () {
      for (final source in [
        '''let Joined = Table.NestedJoin(Left, {"id", "id"}, Right, {"rid", "rid"}, "J"), Expanded = Table.ExpandTableColumn(Joined, "J", {"value"}) in Expanded''',
        '''let Joined = Table.NestedJoin(Left, {"missing"}, Right, {"rid"}, "J"), Expanded = Table.ExpandTableColumn(Joined, "J", {"value"}) in Expanded''',
        '''let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"), Expanded = Table.ExpandTableColumn(Joined, "J", {"missing"}) in Expanded''',
        '''let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"), Expanded = Table.ExpandTableColumn(Joined, "J", {"value", "value"}) in Expanded''',
        '''let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"), Expanded = Table.ExpandTableColumn(Joined, "J", {"value"}, {"label"}) in Expanded''',
        '''let Joined = Table.NestedJoin(Left, {"id", "label"}, Right, {"rid"}, "J"), Expanded = Table.ExpandTableColumn(Joined, "J", {"value"}) in Expanded''',
        '''let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"), Expanded = Table.ExpandTableColumn(Joined, "wrong", {"value"}) in Expanded''',
        '''let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"), Expanded = Table.ExpandTableColumn(Joined, "J", {"value", "extra"}, {"only-one"}) in Expanded''',
      ]) {
        final result = _compile(source);
        expect(result.isSuccess, isFalse, reason: source);
        expect(result.diagnostics.single.span.startOffset, greaterThan(0));
      }
    });

    test('rejects unknown inputs and unbound key types', () {
      const unknown = '''
        let Joined = Table.NestedJoin(Left, {"id"}, Other, {"rid"}, "J"),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
        in Expanded
      ''';
      expect(
        _compile(unknown, sourceNames: const {'Left', 'Right', 'Other'})
            .diagnostics.single.code,
        'm.compileNestedJoinSourceUnsupported',
      );

      final missingType = MParser(
        sourceNames: const {'Left', 'Right'},
      ).parse('''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
        in Expanded
      ''');
      final missingResult = MTransformPlanCompiler(
        columnIdsByName: const {},
        sourceColumnIdsByName: const {
          'Left': _leftColumns,
          'Right': _rightColumns,
        },
      ).compile(missingType.query!, revision: 0);
      expect(missingResult.diagnostics.single.code,
          'm.compileNestedJoinKeyTypeUnsupported');
    });
  });
}
