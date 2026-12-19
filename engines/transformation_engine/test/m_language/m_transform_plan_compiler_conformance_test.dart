import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('MTransformPlanCompiler conformance', () {
    test('lowers the supported F018-F034 Table transformation corpus', () {
      const columns = {
        'amount': 'amount-id',
        'name': 'name-id',
        'first': 'first-id',
        'last': 'last-id',
        'team': 'team-id',
        'attribute': 'attribute-id',
        'value': 'value-id',
        'tax': 'tax-id',
      };
      const types = {
        'amount': 'decimal',
        'name': 'text',
        'first': 'text',
        'last': 'text',
        'team': 'text',
        'attribute': 'text',
        'value': 'decimal',
        'tax': 'decimal',
      };
      final compiler = MTransformPlanCompiler(
        columnIdsByName: columns,
        logicalTypesByName: types,
      );

      TransformStep compileSingle(String expression) {
        final parsed = MParser().parse('let Output = $expression in Output');
        expect(parsed.isSuccess, isTrue, reason: expression);
        final compiled = compiler.compile(parsed.query!, revision: 7);
        expect(compiled.isSuccess, isTrue, reason: expression);
        return compiled.plan!.steps.single;
      }

      expect(
        compileSingle(
          'Table.TransformColumnTypes(Source, {{"amount", Decimal.Type}})',
        ).operator,
        'convertTypes',
      );
      expect(
        compileSingle(
          'Table.SplitColumn(Source, "name", Splitter.SplitTextByDelimiter(",", QuoteStyle.None), {"first", "last"})',
        ).operator,
        'splitColumn',
      );
      expect(
        compileSingle(
          'Table.CombineColumns(Source, {"first", "last"}, Combiner.CombineTextByDelimiter(" ", QuoteStyle.None), "name")',
        ).operator,
        'combineColumns',
      );
      expect(
        compileSingle(
          'Table.ReplaceValue(Source, "old", "new", Replacer.ReplaceValue, {"name"})',
        ).operator,
        'replaceValue',
      );
      expect(
        compileSingle(
          'Table.Group(Source, {"team"}, {{"Rows", each Table.RowCount(_), Int64.Type}, {"Total", each List.Sum([amount]), Decimal.Type}})',
        ).operator,
        'group',
      );
      expect(
        compileSingle(
          'Table.Unpivot(Source, {"amount", "tax"}, "attribute", "value")',
        ).operator,
        'unpivot',
      );
      final pivot = compileSingle(
        'Table.Pivot(Source, {"North", "South"}, "attribute", "value", List.Sum)',
      );
      final pivotValues = pivot.structuredArgs['pivotValues']!
          as ListTransformArgument;
      expect(pivot.operator, 'pivot');
      expect(
        pivotValues.values.map(
          (value) => (value as ScalarTransformArgument).value,
        ),
        const [TextValue('North'), TextValue('South')],
      );
      expect(
        (pivot.structuredArgs['aggregate'] as ScalarTransformArgument).value,
        const TextValue('sum'),
      );
      final emptyPivot = compileSingle(
        'Table.Pivot(Source, {}, "attribute", "value")',
      );
      expect(
        (emptyPivot.structuredArgs['pivotValues'] as ListTransformArgument)
            .values,
        isEmpty,
      );
      expect(
        compileSingle('Table.Distinct(Source)').structuredArgs.keys,
        contains('keyColumnIds'),
      );

      final combined = MParser().parse(
        'let Alias = Source, Output = Table.Combine({Source, Alias}) in Output',
      );
      final appendPlan = compiler.compile(combined.query!, revision: 7);
      expect(appendPlan.isSuccess, isTrue);
      expect(appendPlan.plan!.steps.single.operator, 'append');
      expect(appendPlan.plan!.steps.single.inputRefs, hasLength(2));
    });

    test('fails nested joins closed with a call-site diagnostic', () {
      const source =
          'let Output = Table.NestedJoin(Source, {"id"}, Other, {"id"}, "Joined", JoinKind.LeftOuter) in Output';
      final parsed = MParser(sourceNames: const {'Source', 'Other'}).parse(source);
      expect(parsed.isSuccess, isTrue);
      final result = MTransformPlanCompiler(
        columnIdsByName: const {'id': 'id'},
      ).compile(parsed.query!, revision: 0);

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'm.compileNestedJoinSemanticsUnsupported');
      expect(result.diagnostics.single.span.startOffset,
          source.indexOf('Table.NestedJoin'));
      expect(result.diagnostics.single.span.line, 1);
      expect(result.diagnostics.single.span.column, greaterThan(1));
    });

    test('fails unsupported date-only conversion at the exact table call span', () {
      const source =
          'let Typed = Table.TransformColumnTypes(Source, {{"amount", Date.Type}}) in Typed';
      final parsed = MParser().parse(source);
      expect(parsed.isSuccess, isTrue);
      final result = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 0);

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'm.compileTypeUnsupported');
      expect(result.diagnostics.single.span.startOffset,
          source.indexOf('Table.TransformColumnTypes'));
    });

    test('executes the compiled F023 conversion through the local handler', () async {
      final parsed = MParser().parse(
        'let Typed = Table.TransformColumnTypes(Source, {{"amount", Decimal.Type}}) in Typed',
      );
      final compiled = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 2);
      final input = QueryBatch(
        columns: const [
          QueryColumn(
            id: 'amount-id',
            name: 'amount',
            logicalType: 'text',
            nullable: false,
          ),
        ],
        rows: const [<TypedValue>[TextValue('42.5')]],
      );
      final results = await StructuredTransformationEngine.withDefaultHandlers()
          .evaluateStructured(
            compiled.plan!,
            {'Source': input},
            OperationContext(
              correlationId: 'm-compiled-conversion',
              cancellation: CancellationToken(),
              deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
              budget: const ExecutionBudget(
                maxRows: 100,
                maxBytes: 4096,
                timeout: Duration(seconds: 10),
                maxConcurrency: 1,
              ),
            ),
          )
          .toList();

      expect(compiled.isSuccess, isTrue);
      expect(results.single, isA<EngineSuccess<QueryBatch>>());
      final output = (results.single as EngineSuccess<QueryBatch>).value;
      expect(output.columns.single.logicalType, 'decimal');
      expect(output.rows.single.single, const DecimalValue('42.5'));
    });

    test('preserves input and declared pivot category order', () {
      final parsed = MParser().parse(
        'let Output = Table.Pivot(Source, {"z", "a"}, "attribute", "value") in Output',
      );
      final compiled = MTransformPlanCompiler(
        columnIdsByName: const {
          'keyZ': 'z-key',
          'keyA': 'a-key',
          'attribute': 'attr-id',
          'value': 'value-id',
        },
      ).compile(parsed.query!, revision: 0);

      expect(compiled.isSuccess, isTrue);
      final step = compiled.plan!.steps.single;
      expect(
        (step.structuredArgs['keyColumnIds'] as ListTransformArgument).values
            .map((value) => (value as ScalarTransformArgument).value),
        const [TextValue('z-key'), TextValue('a-key')],
      );
      expect(
        (step.structuredArgs['pivotValues'] as ListTransformArgument).values
            .map((value) => (value as ScalarTransformArgument).value),
        const [TextValue('z'), TextValue('a')],
      );
    });

    test('lowers List.Count to null-inclusive Group item counting', () async {
      final parsed = MParser().parse(
        'let Output = Table.Group(Source, {"team"}, {{"Items", each List.Count([amount]), Int64.Type}}) in Output',
      );
      final compiled = MTransformPlanCompiler(
        columnIdsByName: const {'team': 'team-id', 'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 1);

      expect(compiled.isSuccess, isTrue);
      final aggregate = (compiled.plan!.steps.single.structuredArgs['aggregates']!
          as ListTransformArgument).values.single as RecordTransformArgument;
      expect(
        (aggregate.fields['operation'] as ScalarTransformArgument).value,
        const TextValue('countListItems'),
      );
      expect(
        (aggregate.fields['sourceColumnId'] as ScalarTransformArgument).value,
        const TextValue('amount-id'),
      );

      final input = QueryBatch(
        columns: const [
          QueryColumn(
            id: 'team-id',
            name: 'team',
            logicalType: 'text',
            nullable: false,
          ),
          QueryColumn(
            id: 'amount-id',
            name: 'amount',
            logicalType: 'text',
            nullable: true,
          ),
        ],
        rows: const [
          [TextValue('A'), NullValue()],
          [TextValue('A'), TextValue('value')],
        ],
      );
      final results = await StructuredTransformationEngine.withDefaultHandlers()
          .evaluateStructured(
            compiled.plan!,
            {'Source': input},
            OperationContext(
              correlationId: 'm-list-count',
              cancellation: CancellationToken(),
              deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
              budget: const ExecutionBudget(
                maxRows: 100,
                maxBytes: 4096,
                timeout: Duration(seconds: 10),
                maxConcurrency: 1,
              ),
            ),
          )
          .toList();

      expect(results.single, isA<EngineSuccess<QueryBatch>>());
      final output = (results.single as EngineSuccess<QueryBatch>).value;
      expect(output.rows.single.last, const IntegerValue(2));
    });

    test('fails Group when source type binding cannot prove result semantics', () {
      const source =
          'let Output = Table.Group(Source, {"team"}, {{"Total", each List.Sum([amount]), Decimal.Type}}) in Output';
      final parsed = MParser().parse(source);
      final result = MTransformPlanCompiler(
        columnIdsByName: const {'team': 'team-id', 'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 0);

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'm.compileGroupTypeMismatch');
      expect(result.diagnostics.single.span.startOffset,
          source.indexOf('Table.Group'));
    });

  });
}
