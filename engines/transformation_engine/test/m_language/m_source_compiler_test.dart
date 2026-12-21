import 'package:dashboard_transformation_engine/transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  group('MSourceCompiler', () {
    test(
      'parses editable text and lowers it with the current typed schema',
      () {
        final compiler = MSourceCompiler(
          columnIdsByName: const {'amount': 'amount-id'},
          logicalTypesByName: const {'amount': 'decimal'},
        );

        final result = compiler.compile(
          'let Output = Table.SelectColumns(Source, {"amount"}) in Output',
          revision: 9,
        );

        expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
        expect(result.plan!.revision, 9);
        expect(result.plan!.declaredInputs, ['Source']);
        expect(result.plan!.steps.single.operator, 'selectColumns');
      },
    );

    test('preserves parser diagnostics and one-based source locations', () {
      const source =
          'let Output = Table.SelectColumns(Source, {"amount" in Output';
      final result = MSourceCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(source, revision: 1);

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics, hasLength(1));
      expect(result.diagnostics.single.span.line, 1);
      expect(result.diagnostics.single.span.column, greaterThan(1));
      expect(
        result.diagnostics.single.span.startOffset,
        lessThan(source.length),
      );
    });

    test('returns compile errors at the offending M call site', () {
      const source =
          'let\n'
          '  Output = Table.SelectColumns(Source, {"not-present"})\n'
          'in Output';
      final result = MSourceCompiler(
        columnIdsByName: const {'amount': 'amount-id'},
      ).compile(source, revision: 1);

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.span.line, 2);
      expect(result.diagnostics.single.span.column, greaterThan(1));
      expect(
        source.substring(
          result.diagnostics.single.span.startOffset,
          result.diagnostics.single.span.endOffset,
        ),
        contains('SelectColumns'),
      );
    });

    test('rejects rename aliases that collide after M lowering', () {
      final result =
          MSourceCompiler(
            columnIdsByName: const {'amount': 'amount-id', 'tax': 'tax-id'},
          ).compile(
            'let Output = Table.RenameColumns(Source, '
            '{{"amount", "value"}, {"tax", "value"}}) in Output',
            revision: 1,
          );

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.span.line, 1);
    });

    test(
      'keeps the compiler instance immutable across concurrent edits',
      () async {
        final compiler = MSourceCompiler(
          columnIdsByName: const {'amount': 'amount-id', 'name': 'name-id'},
        );
        final outputs = await Future.wait([
          Future(
            () => compiler.compile(
              'let Output = Table.SelectColumns(Source, {"amount"}) in Output',
              revision: 3,
            ),
          ),
          Future(
            () => compiler.compile(
              'let Output = Table.SelectColumns(Source, {"name"}) in Output',
              revision: 4,
            ),
          ),
        ]);

        expect(outputs.every((result) => result.isSuccess), isTrue);
        expect(outputs.map((result) => result.plan!.revision), [3, 4]);
        expect(
          outputs.map(
            (result) =>
                ((result.plan!.steps.single.structuredArgs['columnIds']
                                as ListTransformArgument)
                            .values
                            .single
                        as ScalarTransformArgument)
                    .value,
          ),
          const [TextValue('amount-id'), TextValue('name-id')],
        );
      },
    );

    test('binds multiple M source names to stable authorized input IDs', () {
      final result =
          MSourceCompiler(
            columnIdsByName: const {},
            sourceColumnIdsByName: const {
              'Orders': {'amount': 'orders-amount'},
              'Returns': {'amount': 'returns-amount'},
            },
            sourceLogicalTypesByName: const {
              'Orders': {'amount': 'decimal'},
              'Returns': {'amount': 'decimal'},
            },
            sourceIdsByName: const {
              'Orders': 'source-orders-01',
              'Returns': 'source-returns-02',
            },
          ).compile(
            'let Output = Table.Combine({Orders, Returns}) in Output',
            revision: 1,
          );

      expect(result.isSuccess, isTrue, reason: '${result.diagnostics}');
      expect(result.plan!.declaredInputs, [
        'source-orders-01',
        'source-returns-02',
      ]);
      expect(result.plan!.steps.single.inputRefs.map((ref) => ref.id), [
        'source-orders-01',
        'source-returns-02',
      ]);
    });

    test('rejects ambiguous aliases that map to the same stable input', () {
      final result =
          MSourceCompiler(
            columnIdsByName: const {},
            sourceColumnIdsByName: const {
              'Orders': {'amount': 'orders-amount'},
              'Returns': {'amount': 'returns-amount'},
            },
            sourceIdsByName: const {
              'Orders': 'source-1',
              'Returns': 'source-1',
            },
          ).compile(
            'let Output = Table.Combine({Orders, Returns}) in Output',
            revision: 1,
          );

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'm.compileSourceInputsInvalid');
    });

    test(
      'preserves exact grouped decimal sums and ignores NULL values',
      () async {
        final compiler = MSourceCompiler(
          columnIdsByName: const {'team': 'team-id', 'amount': 'amount-id'},
          logicalTypesByName: const {'team': 'text', 'amount': 'decimal'},
        );
        final compiled = compiler.compile(
          'let Output = Table.Group(Source, {"team"}, '
          '{{"Total", each List.Sum([amount]), Decimal.Type}}) in Output',
          revision: 1,
        );
        expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
        final input = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(id: 'team-id', name: 'team', logicalType: 'text'),
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'decimal',
            ),
          ],
          rows: const [
            [TextValue('A'), DecimalValue('0.100000000000000001')],
            [TextValue('A'), DecimalValue('0.2')],
            [TextValue('A'), NullValue()],
            [TextValue('B'), DecimalValue('9007199254740993.125')],
            [NullValue(), DecimalValue('1.25')],
          ],
        );

        final output =
            await StructuredTransformationEngine.withDefaultHandlers()
                .evaluateStructured(compiled.plan!, {
                  'Source': input,
                }, _context())
                .single;

        expect(output, isA<EngineSuccess<QueryBatch>>());
        expect((output as EngineSuccess<QueryBatch>).value.rows, const [
          [TextValue('A'), DecimalValue('0.300000000000000001')],
          [TextValue('B'), DecimalValue('9007199254740993.125')],
          [NullValue(), DecimalValue('1.25')],
        ]);
      },
    );

    test(
      'masks invalid and overflowing Int64 conversions without zero coercion',
      () async {
        final compiled =
            MSourceCompiler(
              columnIdsByName: const {'amount': 'amount-id'},
              logicalTypesByName: const {'amount': 'text'},
            ).compile(
              'let Output = Table.TransformColumnTypes(Source, '
              '{{"amount", Int64.Type}}) in Output',
              revision: 1,
            );
        expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
        final input = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'text',
              nullable: true,
            ),
          ],
          rows: const [
            [TextValue('7')],
            [TextValue('9007199254740992')],
            [TextValue('not-a-number')],
            [NullValue()],
          ],
        );
        final context = _context();

        final result =
            await StructuredTransformationEngine.withDefaultHandlers()
                .evaluateStructuredWithErrors(compiled.plan!, {
                  'Source': TransformErrorPage(batch: input, issues: const []),
                }, context)
                .single;

        expect(result, isA<EngineSuccess<TransformErrorPage>>());
        final output = (result as EngineSuccess<TransformErrorPage>).value;
        expect(output.batch.rows, const [
          [IntegerValue(7)],
          [NullValue()],
          [NullValue()],
          [NullValue()],
        ]);
        expect(
          output.issues.map((issue) => (issue.rowIndex, issue.code)),
          const [(1, 'conversion.overflow'), (2, 'conversion.invalid')],
        );
      },
    );

    test(
      'executes joined stable source IDs with NULL-key and duplicate fanout',
      () async {
        final compiled =
            MSourceCompiler(
              columnIdsByName: const {},
              sourceColumnIdsByName: const {
                'Orders': {'id': 'orders-id'},
                'Returns': {'rid': 'returns-id', 'value': 'returns-value'},
              },
              sourceLogicalTypesByName: const {
                'Orders': {'id': 'integer'},
                'Returns': {'rid': 'integer', 'value': 'text'},
              },
              sourceIdsByName: const {
                'Orders': 'source-orders',
                'Returns': 'source-returns',
              },
            ).compile(
              'let Joined = Table.NestedJoin(Orders, {"id"}, Returns, '
              '{"rid"}, "J", JoinKind.LeftOuter), '
              'Expanded = Table.ExpandTableColumn(Joined, "J", {"value"}) '
              'in Expanded',
              revision: 1,
            );
        expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
        final orders = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(id: 'orders-id', name: 'id', logicalType: 'integer'),
          ],
          rows: const [
            [NullValue()],
            [IntegerValue(1)],
          ],
        );
        final returns = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(id: 'returns-id', name: 'rid', logicalType: 'integer'),
            QueryColumn(
              id: 'returns-value',
              name: 'value',
              logicalType: 'text',
            ),
          ],
          rows: const [
            [NullValue(), TextValue('null-key-does-not-match')],
            [IntegerValue(1), TextValue('first')],
            [IntegerValue(1), TextValue('second')],
          ],
        );

        final result =
            await StructuredTransformationEngine.withDefaultHandlers()
                .evaluateStructured(compiled.plan!, {
                  'source-orders': orders,
                  'source-returns': returns,
                }, _context())
                .single;

        expect(result, isA<EngineSuccess<QueryBatch>>());
        expect((result as EngineSuccess<QueryBatch>).value.rows, const [
          [NullValue(), NullValue()],
          [IntegerValue(1), TextValue('first')],
          [IntegerValue(1), TextValue('second')],
        ]);
      },
    );

    test('sorts multiple M keys with explicit NULL placement', () async {
      final compiled =
          MSourceCompiler(
            columnIdsByName: const {'team': 'team-id', 'amount': 'amount-id'},
            logicalTypesByName: const {'team': 'text', 'amount': 'integer'},
          ).compile(
            'let Output = Table.Sort(Source, '
            '{{"team", Order.Ascending}, {"amount", Order.Descending}}) '
            'in Output',
            revision: 1,
          );
      expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
      final input = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'team-id', name: 'team', logicalType: 'text'),
          QueryColumn(id: 'amount-id', name: 'amount', logicalType: 'integer'),
        ],
        rows: const [
          [TextValue('A'), IntegerValue(1)],
          [TextValue('A'), IntegerValue(3)],
          [TextValue('B'), IntegerValue(2)],
          [NullValue(), IntegerValue(9)],
        ],
      );

      final output = await _execute(compiled.plan!, {'Source': input});

      expect(output.rows, const [
        [NullValue(), IntegerValue(9)],
        [TextValue('A'), IntegerValue(3)],
        [TextValue('A'), IntegerValue(1)],
        [TextValue('B'), IntegerValue(2)],
      ]);
    });

    test('deduplicates M rows by key with a stable first-row choice', () async {
      final compiled =
          MSourceCompiler(
            columnIdsByName: const {'key': 'key-id', 'label': 'label-id'},
            logicalTypesByName: const {'key': 'integer', 'label': 'text'},
          ).compile(
            'let Output = Table.Distinct(Source, {"key"}) in Output',
            revision: 1,
          );
      expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
      final input = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'key-id', name: 'key', logicalType: 'integer'),
          QueryColumn(id: 'label-id', name: 'label', logicalType: 'text'),
        ],
        rows: const [
          [IntegerValue(1), TextValue('first')],
          [IntegerValue(1), TextValue('duplicate')],
          [IntegerValue(2), TextValue('other')],
        ],
      );

      final output = await _execute(compiled.plan!, {'Source': input});

      expect(output.rows, const [
        [IntegerValue(1), TextValue('first')],
        [IntegerValue(2), TextValue('other')],
      ]);
    });

    test('does not conflate M NULL, numeric zero, and empty text', () async {
      final compiled =
          MSourceCompiler(
            columnIdsByName: const {'amount': 'amount-id', 'label': 'label-id'},
            logicalTypesByName: const {'amount': 'integer', 'label': 'text'},
          ).compile(
            'let Amounts = Table.ReplaceValue(Source, null, 8, '
            'Replacer.ReplaceValue, {"amount"}), '
            'Output = Table.ReplaceValue(Amounts, null, "missing", '
            'Replacer.ReplaceValue, {"label"}) in Output',
            revision: 1,
          );
      expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
      final input = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(id: 'amount-id', name: 'amount', logicalType: 'integer'),
          QueryColumn(id: 'label-id', name: 'label', logicalType: 'text'),
        ],
        rows: const [
          [NullValue(), NullValue()],
          [IntegerValue(0), TextValue('')],
          [IntegerValue(8), TextValue('0')],
        ],
      );

      final output = await _execute(compiled.plan!, {'Source': input});

      expect(output.rows, const [
        [IntegerValue(8), TextValue('missing')],
        [IntegerValue(0), TextValue('')],
        [IntegerValue(8), TextValue('0')],
      ]);
    });

    test(
      'executes M split and combine with missing-part NULL propagation',
      () async {
        final compiled =
            MSourceCompiler(
              columnIdsByName: const {'address': 'address-id'},
              logicalTypesByName: const {'address': 'text'},
            ).compile(
              'let Split = Table.SplitColumn(Source, "address", '
              'Splitter.SplitTextByDelimiter("|", QuoteStyle.None), '
              '{"city", "region"}), '
              'Output = Table.CombineColumns(Split, {"city", "region"}, '
              'Combiner.CombineTextByDelimiter(" ", QuoteStyle.None), "label") '
              'in Output',
              revision: 1,
            );
        expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
        final input = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(id: 'address-id', name: 'address', logicalType: 'text'),
          ],
          rows: const [
            [TextValue('North|Harbor')],
            [TextValue('South')],
          ],
        );

        final output = await _execute(compiled.plan!, {'Source': input});

        expect(output.columns.map((column) => column.name), ['label']);
        expect(output.rows, const [
          [TextValue('North Harbor')],
          [NullValue()],
        ]);
      },
    );

    test('rejects empty M split delimiters with a source-located error', () {
      final result =
          MSourceCompiler(columnIdsByName: const {'address': 'address-id'})
              .compile(
                'let Output = Table.SplitColumn(Source, "address", '
                'Splitter.SplitTextByDelimiter("", QuoteStyle.None), '
                '{"city", "region"}) in Output',
                revision: 1,
              );

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.span.line, 1);
      expect(result.diagnostics.single.code, isNotEmpty);
    });

    test(
      'appends M inputs without changing typed values or row order',
      () async {
        final compiled =
            MSourceCompiler(
              columnIdsByName: const {'amount': 'amount-id'},
              logicalTypesByName: const {'amount': 'decimal'},
              sourceColumnIdsByName: const {
                'Source': {'amount': 'amount-id'},
                'Other': {'amount': 'amount-id'},
              },
              sourceLogicalTypesByName: const {
                'Source': {'amount': 'decimal'},
                'Other': {'amount': 'decimal'},
              },
              sourceIdsByName: const {'Other': 'source-other'},
            ).compile(
              'let Output = Table.Combine({Source, Other}) in Output',
              revision: 1,
            );
        expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
        final first = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'decimal',
            ),
          ],
          rows: const [
            [DecimalValue('0.1')],
          ],
        );
        final second = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'decimal',
            ),
          ],
          rows: const [
            [DecimalValue('9007199254740993.125')],
          ],
        );

        final output = await _execute(compiled.plan!, {
          'Source': first,
          'source-other': second,
        });

        expect(output.rows, const [
          [DecimalValue('0.1')],
          [DecimalValue('9007199254740993.125')],
        ]);

        final incompatible = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(id: 'different-id', name: 'other', logicalType: 'text'),
          ],
          rows: const [
            [TextValue('not-compatible')],
          ],
        );
        final rejected =
            await StructuredTransformationEngine.withDefaultHandlers()
                .evaluateStructured(compiled.plan!, {
                  'Source': first,
                  'source-other': incompatible,
                }, _context())
                .single;
        expect(rejected, isA<EngineFailed<QueryBatch>>());
      },
    );

    test(
      'executes M pivot and unpivot preserving typed values and NULLs',
      () async {
        final pivot =
            MSourceCompiler(
              columnIdsByName: const {
                'region': 'region-id',
                'month': 'month-id',
                'amount': 'amount-id',
              },
              logicalTypesByName: const {
                'region': 'text',
                'month': 'text',
                'amount': 'decimal',
              },
            ).compile(
              'let Output = Table.Pivot(Source, {"Jan", "Feb"}, '
              '"month", "amount", List.Sum) in Output',
              revision: 1,
            );
        expect(pivot.isSuccess, isTrue, reason: '${pivot.diagnostics}');
        final source = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(id: 'region-id', name: 'region', logicalType: 'text'),
            QueryColumn(id: 'month-id', name: 'month', logicalType: 'text'),
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'decimal',
            ),
          ],
          rows: const [
            [TextValue('North'), TextValue('Jan'), DecimalValue('0.1')],
            [TextValue('North'), TextValue('Jan'), DecimalValue('0.2')],
            [TextValue('North'), TextValue('Feb'), NullValue()],
          ],
        );
        final pivoted = await _execute(pivot.plan!, {'Source': source});
        expect(pivoted.rows, const [
          [TextValue('North'), DecimalValue('0.3'), NullValue()],
        ]);

        final unpivot =
            MSourceCompiler(
              columnIdsByName: const {
                'region': 'region-id',
                'jan': 'jan-id',
                'feb': 'feb-id',
              },
              logicalTypesByName: const {
                'region': 'text',
                'jan': 'integer',
                'feb': 'integer',
              },
            ).compile(
              'let Output = Table.Unpivot(Source, {"jan", "feb"}, '
              '"period", "amount") in Output',
              revision: 1,
            );
        expect(unpivot.isSuccess, isTrue, reason: '${unpivot.diagnostics}');
        final wide = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(id: 'region-id', name: 'region', logicalType: 'text'),
            QueryColumn(id: 'jan-id', name: 'jan', logicalType: 'integer'),
            QueryColumn(id: 'feb-id', name: 'feb', logicalType: 'integer'),
          ],
          rows: const [
            [TextValue('North'), IntegerValue(2), NullValue()],
          ],
        );
        final unpivoted = await _execute(unpivot.plan!, {'Source': wide});
        expect(unpivoted.rows, const [
          [TextValue('North'), TextValue('jan'), IntegerValue(2)],
          [TextValue('North'), TextValue('feb'), NullValue()],
        ]);
      },
    );

    test(
      'rejects duplicate M pivot cells when no aggregate is declared',
      () async {
        final compiled =
            MSourceCompiler(
              columnIdsByName: const {
                'region': 'region-id',
                'month': 'month-id',
                'amount': 'amount-id',
              },
              logicalTypesByName: const {
                'region': 'text',
                'month': 'text',
                'amount': 'integer',
              },
            ).compile(
              'let Output = Table.Pivot(Source, {"Jan"}, "month", "amount") '
              'in Output',
              revision: 1,
            );
        expect(compiled.isSuccess, isTrue, reason: '${compiled.diagnostics}');
        final input = QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(id: 'region-id', name: 'region', logicalType: 'text'),
            QueryColumn(id: 'month-id', name: 'month', logicalType: 'text'),
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'integer',
            ),
          ],
          rows: const [
            [TextValue('North'), TextValue('Jan'), IntegerValue(1)],
            [TextValue('North'), TextValue('Jan'), IntegerValue(2)],
          ],
        );

        final result =
            await StructuredTransformationEngine.withDefaultHandlers()
                .evaluateStructured(compiled.plan!, {
                  'Source': input,
                }, _context())
                .single;

        expect(result, isA<EngineFailed<QueryBatch>>());
        expect(
          (result as EngineFailed<QueryBatch>).failure.code,
          'D04_PIVOT_DUPLICATE_CELL',
        );
      },
    );
  });
}

OperationContext _context() => OperationContext(
  correlationId: 'm-source-compiler',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: 1024 * 1024,
    timeout: Duration(seconds: 10),
    maxConcurrency: 1,
  ),
);

Future<QueryBatch> _execute(
  TransformPlan plan,
  Map<String, QueryBatch> inputs,
) async {
  final result = await StructuredTransformationEngine.withDefaultHandlers()
      .evaluateStructured(plan, inputs, _context())
      .single;
  if (result case EngineSuccess<QueryBatch>(:final value)) return value;
  throw StateError('M plan did not return a bounded result.');
}
