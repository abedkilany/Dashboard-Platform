// Authored Part A source tests; do not execute until Part B is authorized.
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('MTransformPlanCompiler', () {
    test('compiles compound and null predicates to a typed V2 plan', () {
      final parsed = MParser().parse(
        'let Filtered = Table.SelectRows(Source, each ([amount] = null or [amount] > 0) and not ([amount] = 4)) in Filtered',
      );
      final compiled = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 0);

      expect(parsed.isSuccess, isTrue);
      expect(compiled.isSuccess, isTrue);
      expect(compiled.plan!.schemaVersion, 2);
      expect(
        TransformOperatorCatalog.forId(compiled.plan!.steps.single.operator)!
            .validate(compiled.plan!.steps.single),
        isNull,
      );
    });

    test('compiles stable ID projection, rename and sort order', () {
      final parsed = MParser().parse('''
        let Selected = Table.SelectColumns(Source, {"amount"}),
            Renamed = Table.RenameColumns(Selected, {{"amount", "Total"}}),
            Sorted = Table.Sort(Renamed, {{"Total", Order.Descending}})
        in Sorted
      ''');
      final compiled = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 3);

      expect(parsed.isSuccess, isTrue);
      expect(compiled.isSuccess, isTrue);
      expect(compiled.plan!.revision, 3);
      expect(compiled.plan!.steps.map((step) => step.operator), [
        'selectColumns',
        'renameColumns',
        'sortRows',
      ]);
      expect(compiled.plan!.steps.last.inputRefs.single.id, 'Renamed');
      final sortKeys =
          compiled.plan!.steps.last.structuredArgs['keys']!
              as ListTransformArgument;
      final descending = sortKeys.values.single as RecordTransformArgument;
      expect(
        ((descending.fields['columnId'] as ScalarTransformArgument).value
                as TextValue)
            .value,
        'amount-id',
      );
      expect(
        ((descending.fields['ascending'] as ScalarTransformArgument).value
                as BooleanValue)
            .value,
        isFalse,
      );
      expect(
        ((descending.fields['nullsFirst'] as ScalarTransformArgument).value
                as BooleanValue)
            .value,
        isFalse,
      );
    });

    test('compiles error discovery and a terminal typed profile step', () {
      final errorQuery = MParser().parse(
        'let Errors = Table.SelectRowsWithErrors(Source, {"amount"}) in Errors',
      );
      final profileQuery = MParser().parse(
        'let Stats = Table.Profile(Source) in Stats',
      );
      final compiler = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id', 'name': 'name-id'},
      );

      expect(errorQuery.isSuccess, isTrue);
      expect(
        compiler
            .compile(errorQuery.query!, revision: 0)
            .plan!
            .steps
            .single
            .operator,
        'selectRowsWithErrors',
      );
      expect(profileQuery.isSuccess, isTrue);
      final profile = compiler.compile(profileQuery.query!, revision: 0);
      expect(profile.isSuccess, isTrue);
      expect(profile.plan!.steps.single.operator, 'profile');
      expect(profile.plan!.steps.single.structuredArgs, isEmpty);

      final explicit = MParser().parse(
        'let Stats = Table.Profile(Source, null, {"amount"}) in Stats',
      );
      final compiled = compiler.compile(explicit.query!, revision: 0);
      final columns =
          compiled.plan!.steps.single.structuredArgs['columnIds']
              as ListTransformArgument;
      final column = columns.values.single as ScalarTransformArgument;
      expect((column.value as TextValue).value, 'amount-id');
    });

    test('rejects unresolved stable column IDs and unsupported semantics', () {
      final parsed = MParser().parse(
        'let Selected = Table.SelectColumns(Source, {"missing"}) in Selected',
      );
      final result = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 0);

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'm.compileUnknownColumn');

      final projected = MParser().parse('''
        let Selected = Table.SelectColumns(Source, {"amount"}),
            Removed = Table.SelectColumns(Selected, {"name"})
        in Removed
      ''');
      final removed = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id', 'name': 'name-id'},
      ).compile(projected.query!, revision: 0);
      expect(removed.isSuccess, isFalse);
      expect(removed.diagnostics.single.code, 'm.compileUnknownColumn');
    });
  });
}
