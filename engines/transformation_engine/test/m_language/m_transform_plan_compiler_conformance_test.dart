import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  group('MTransformPlanCompiler conformance', () {
    test('lowers multi-column replacements and prunes unused steps', () {
      final parsed = MParser().parse('''
        let Replaced = Table.ReplaceValue(Source, null, "", Replacer.ReplaceValue, {"first", "last"}),
            Unused = Table.SelectColumns(Source, {"first"})
        in Replaced
      ''');
      expect(parsed.isSuccess, isTrue);
      final compiler = MTransformPlanCompiler(
        columnIdsByName: {'first': 'first-id', 'last': 'last-id'},
      );
      final result = compiler.compile(parsed.query!, revision: 7);
      expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
      final steps = result.plan!.steps;
      expect(steps.map((step) => step.operator), [
        'replaceValue',
        'replaceValue',
      ]);
      expect(steps.last.id, 'Replaced');
      expect(steps.last.inputRefs.single.id, steps.first.id);
      expect(
        steps.map(
          (step) =>
              ((step.structuredArgs['columnId'] as ScalarTransformArgument)
                          .value
                      as TextValue)
                  .value,
        ),
        ['first-id', 'last-id'],
      );
    });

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
          'Table.SplitColumn(Source, "name", Splitter.SplitTextByDelimiter(",", QuoteStyle.None), {"given", "family"})',
        ).operator,
        'splitColumn',
      );
      expect(
        compileSingle(
          'Table.CombineColumns(Source, {"first", "last"}, Combiner.CombineTextByDelimiter(" ", QuoteStyle.None), "fullName")',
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
          'Table.Unpivot(Source, {"amount", "tax"}, "measure", "measureValue")',
        ).operator,
        'unpivot',
      );
      final pivot = compileSingle(
        'Table.Pivot(Source, {"North", "South"}, "attribute", "value", List.Sum)',
      );
      final pivotValues =
          pivot.structuredArgs['pivotValues']! as ListTransformArgument;
      expect(pivot.operator, 'pivot');
      expect(
        pivotValues.values.map(
          (value) =>
              ((value as ScalarTransformArgument).value as TextValue).value,
        ),
        ['North', 'South'],
      );
      expect(
        ((pivot.structuredArgs['aggregate'] as ScalarTransformArgument).value
                as TextValue)
            .value,
        'sum',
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
      final parsed = MParser(sourceNames: const {'Source', 'Other'})
          .parse(source);
      expect(parsed.isSuccess, isTrue);
      final result = MTransformPlanCompiler(columnIdsByName: const {'id': 'id'})
          .compile(parsed.query!, revision: 0);

      expect(result.isSuccess, isFalse);
      expect(
        result.diagnostics.single.code,
        'm.compileNestedJoinMustBeExpandedImmediately',
      );
      expect(
        result.diagnostics.single.span.startOffset,
        source.indexOf('Table.NestedJoin'),
      );
      expect(result.diagnostics.single.span.line, 1);
      expect(result.diagnostics.single.span.column, greaterThan(1));
    });

    test('compiles the approved date-only conversion type', () {
      const source =
          'let Typed = Table.TransformColumnTypes(Source, {{"amount", Date.Type}}) in Typed';
      final parsed = MParser().parse(source);
      expect(parsed.isSuccess, isTrue);
      final result = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 0);

      expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
      final conversions =
          result.plan!.steps.single.structuredArgs['conversions']!
              as ListTransformArgument;
      expect(
        (conversions.values.single as RecordTransformArgument)
            .fields['targetType'],
        const ScalarTransformArgument(TextValue('date')),
      );
    });

    test(
      'executes the compiled F023 conversion through the local handler',
      () async {
        final parsed = MParser().parse(
          'let Typed = Table.TransformColumnTypes(Source, {{"amount", Decimal.Type}}) in Typed',
        );
        final compiled = MTransformPlanCompiler(
          columnIdsByName: const {'amount': 'amount-id'},
        ).compile(parsed.query!, revision: 2);
        final input = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'text',
              nullable: false,
            ),
          ],
          rows: const [
            <TypedValue>[TextValue('42.5')],
          ],
        );
        final results =
            await StructuredTransformationEngine.withDefaultHandlers()
                .evaluateStructured(
                  compiled.plan!,
                  {'Source': input},
                  OperationContext(
                    correlationId: 'm-compiled-conversion',
                    cancellation: CancellationToken(),
                    deadline: DateTime.now().toUtc().add(
                      const Duration(minutes: 1),
                    ),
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
      },
    );

    test('executes M date and time conversions without losing types', () async {
      final cases = <(String, String, String, TypedValue)>[
        ('Date.Type', '2025-12-20', 'date', DateOnlyValue('2025-12-20')),
        ('Time.Type', '12:34:56', 'time', TimeOnlyValue('12:34:56')),
        (
          'DateTime.Type',
          '2025-12-20T12:34:56Z',
          'datetime',
          DateTimeValue(DateTime.utc(2025, 12, 20, 12, 34, 56)),
        ),
      ];
      for (final (mType, text, logicalType, expected) in cases) {
        final source =
            'let Typed = Table.TransformColumnTypes(Source, {{"amount", $mType}}) in Typed';
        final parsed = MParser().parse(source);
        expect(parsed.isSuccess, isTrue, reason: source);
        final compiled = MTransformPlanCompiler(
          columnIdsByName: const {'amount': 'amount-id'},
        ).compile(parsed.query!, revision: 2);
        expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
        final input = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'text',
              nullable: false,
            ),
          ],
          rows: [
            [TextValue(text)],
          ],
        );
        final output =
            await StructuredTransformationEngine.withDefaultHandlers()
                .evaluateStructured(
                  compiled.plan!,
                  {'Source': input},
                  OperationContext(
                    correlationId: 'm-temporal-conversion',
                    cancellation: CancellationToken(),
                    deadline: DateTime.now().toUtc().add(
                      const Duration(minutes: 1),
                    ),
                    budget: const ExecutionBudget(
                      maxRows: 100,
                      maxBytes: 4096,
                      timeout: Duration(seconds: 10),
                      maxConcurrency: 1,
                    ),
                  ),
                )
                .single;
        expect(output, isA<EngineSuccess<QueryBatch>>(), reason: mType);
        final batch = (output as EngineSuccess<QueryBatch>).value;
        expect(batch.columns.single.logicalType, logicalType);
        expect(batch.rows.single.single, expected);
      }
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

    test('covers remaining approved F018-F034 single-table forms', () {
      const cases = <(String, String)>[
        ('Table.SelectColumns(Source, {"amount"})', 'selectColumns'),
        ('Table.RenameColumns(Source, {{"amount", "value"}})', 'renameColumns'),
        ('Table.SelectRows(Source, each [amount] > 0)', 'filterRows'),
        ('Table.Sort(Source, {{"amount", Order.Descending}})', 'sortRows'),
        ('Table.SelectRowsWithErrors(Source)', 'selectRowsWithErrors'),
        ('Table.Profile(Source)', 'profile'),
      ];
      final compiler = MTransformPlanCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
        logicalTypesByName: const {'amount': 'decimal'},
      );
      for (final (expression, operator) in cases) {
        final source = 'let Output = $expression in Output';
        final parsed = MParser().parse(source);
        expect(parsed.isSuccess, isTrue, reason: source);
        final result = compiler.compile(parsed.query!, revision: 1);
        expect(
          result.isSuccess,
          isTrue,
          reason: '$source: ${result.diagnostics}',
        );
        expect(result.plan!.steps.single.operator, operator, reason: source);
      }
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
      expect(
        result.diagnostics.single.span.startOffset,
        source.indexOf('Table.Group'),
      );
    });
  });
}
