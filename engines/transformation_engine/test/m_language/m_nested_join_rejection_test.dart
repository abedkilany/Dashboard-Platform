import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:test/test.dart';

import 'm_nested_join_test_support.dart';

void main() {
  group('M NestedJoin rejection boundaries', () {
    test('rejects unexpanded and escaped nested values at their source spans', () {
      const unexpanded =
          'let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J") in Joined';
      final first = compileNestedJoinSource(unexpanded);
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
      final second = compileNestedJoinSource(escaped);
      expect(second.isSuccess, isFalse);
      expect(second.diagnostics.single.code, 'm.compileJoinExpansionMustBeFinal');

      const trailing = '''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J"),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"}),
            Filtered = Table.SelectRows(Expanded, each [label] = "x")
        in Filtered
      ''';
      final third = compileNestedJoinSource(trailing);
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
        final result = compileNestedJoinSource(source);
        expect(result.isSuccess, isFalse);
        expect(result.diagnostics.single.code,
            'm.compileNestedJoinKindUnsupported');
      }
      const comparer = '''
        let Joined = Table.NestedJoin(Left, {"id"}, Right, {"rid"}, "J", JoinKind.Inner, {Comparer.Ordinal}),
            Expanded = Table.ExpandTableColumn(Joined, "J", {"value"})
        in Expanded
      ''';
      expect(compileNestedJoinSource(comparer).diagnostics.single.code,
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
        final result = compileNestedJoinSource(source);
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
        compileNestedJoinSource(unknown, sourceNames: const {'Left', 'Right', 'Other'})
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
          'Left': leftColumns,
          'Right': rightColumns,
        },
      ).compile(missingType.query!, revision: 0);
      expect(missingResult.diagnostics.single.code,
          'm.compileNestedJoinKeyTypeUnsupported');
    });
  });
}
