import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/charts/chart_data_preparer.dart';
import 'package:dashboard_visualization_engine/src/charts/chart_numeric.dart';
import 'package:dashboard_visualization_engine/src/charts/chart_spec.dart';
import 'package:dashboard_visualization_engine/src/charts/prepared_chart.dart';
import 'package:test/test.dart';

QueryBatch _batch({
  required List<QueryColumn> columns,
  required List<List<TypedValue>> rows,
  bool partial = false,
  List<String> warnings = const <String>[],
}) => QueryBatch(
  columns: columns,
  rows: rows,
  partial: partial,
  warnings: warnings,
);

void main() {
  const preparer = ChartDataPreparer();

  group('ChartDataPreparer', () {
    test('requires one in-range value for a gauge', () {
      final columns = const <QueryColumn>[
        QueryColumn(id: 'value', name: 'Value', logicalType: 'decimal'),
      ];
      final spec = ChartSpec(
        kind: ChartKind.gauge,
        gaugeMinimum: 0,
        gaugeMaximum: 100,
        gaugeTarget: 80,
        series: const <ChartSeriesSpec>[
          ChartSeriesSpec(id: 'value', label: 'Value', valueColumnId: 'value'),
        ],
      );
      final valid = preparer.prepare(
        _batch(
          columns: columns,
          rows: <List<TypedValue>>[
            <TypedValue>[const DecimalValue('72.5')],
          ],
        ),
        spec,
      );
      expect(valid.state, ChartDataState.ready);

      expect(
        () => preparer.prepare(
          _batch(
            columns: columns,
            rows: <List<TypedValue>>[
              <TypedValue>[const DecimalValue('72.5')],
              <TypedValue>[const DecimalValue('73.0')],
            ],
          ),
          spec,
        ),
        throwsA(
          isA<ChartDataException>().having(
            (error) => error.code,
            'code',
            ChartErrorCode.invalidGaugeValue,
          ),
        ),
      );
    });

    test('requires a declared secondary scale for combo data', () {
      final data = _batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
          QueryColumn(id: 'left', name: 'Left', logicalType: 'integer'),
          QueryColumn(id: 'right', name: 'Right', logicalType: 'integer'),
        ],
        rows: <List<TypedValue>>[
          <TypedValue>[const TextValue('a'), IntegerValue(2), IntegerValue(20)],
        ],
      );
      final spec = ChartSpec(
        kind: ChartKind.combo,
        categoryColumnId: 'category',
        series: const <ChartSeriesSpec>[
          ChartSeriesSpec(
            id: 'left',
            label: 'Left',
            valueColumnId: 'left',
            kind: ChartSeriesKind.column,
          ),
          ChartSeriesSpec(
            id: 'right',
            label: 'Right',
            valueColumnId: 'right',
            kind: ChartSeriesKind.line,
            axis: ChartAxis.secondary,
          ),
        ],
      );

      expect(
        () => preparer.prepare(data, spec),
        throwsA(
          isA<ChartDataException>().having(
            (error) => error.code,
            'code',
            ChartErrorCode.invalidCombo,
          ),
        ),
      );
    });

    test('includes zero in cartesian ranges for negative bars', () {
      final range = chartValueRange(<double>[-5, -2], includeZero: true);
      expect(range.minimum, -5);
      expect(range.maximum, 0);
    });

    test('bar projection preserves signed values and category order', () {
      final result = preparer.prepare(
        _batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
            QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('Loss'), IntegerValue(-2)],
            <TypedValue>[TextValue('Gain'), IntegerValue(3)],
          ],
        ),
        ChartSpec(
          kind: ChartKind.bar,
          categoryColumnId: 'category',
          series: const <ChartSeriesSpec>[
            ChartSeriesSpec(
              id: 'amount',
              label: 'Amount',
              valueColumnId: 'value',
            ),
          ],
        ),
      );

      expect(
        result.series.single.points.map((point) => point.category),
        <String>['Loss', 'Gain'],
      );
      expect(result.series.single.points.map((point) => point.value), <double?>[
        -2,
        3,
      ]);
    });

    test(
      'valid combo keeps primary and secondary series on separate scales',
      () {
        final result = preparer.prepare(
          _batch(
            columns: const <QueryColumn>[
              QueryColumn(
                id: 'category',
                name: 'Category',
                logicalType: 'text',
              ),
              QueryColumn(
                id: 'revenue',
                name: 'Revenue',
                logicalType: 'decimal',
              ),
              QueryColumn(id: 'units', name: 'Units', logicalType: 'integer'),
            ],
            rows: const <List<TypedValue>>[
              <TypedValue>[
                TextValue('Jan'),
                DecimalValue('7.50'),
                IntegerValue(25),
              ],
            ],
          ),
          ChartSpec(
            kind: ChartKind.combo,
            categoryColumnId: 'category',
            primaryRange: const ChartAxisRange(minimum: 0, maximum: 10),
            secondaryRange: const ChartAxisRange(minimum: 0, maximum: 100),
            series: const <ChartSeriesSpec>[
              ChartSeriesSpec(
                id: 'revenue',
                label: 'Revenue',
                valueColumnId: 'revenue',
                kind: ChartSeriesKind.column,
              ),
              ChartSeriesSpec(
                id: 'units',
                label: 'Units',
                valueColumnId: 'units',
                kind: ChartSeriesKind.line,
                axis: ChartAxis.secondary,
              ),
            ],
          ),
        );

        expect(result.series.map((series) => series.spec.axis), <ChartAxis>[
          ChartAxis.primary,
          ChartAxis.secondary,
        ]);
        expect(
          result.series.map((series) => series.points.single.value),
          <double?>[7.5, 25],
        );
      },
    );

    test('rejects reversed area-axis ranges', () {
      expect(
        () => preparer.prepare(
          _batch(
            columns: const <QueryColumn>[
              QueryColumn(
                id: 'category',
                name: 'Category',
                logicalType: 'text',
              ),
              QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
            ],
            rows: const <List<TypedValue>>[
              <TypedValue>[TextValue('A'), IntegerValue(1)],
            ],
          ),
          ChartSpec(
            kind: ChartKind.area,
            categoryColumnId: 'category',
            primaryRange: const ChartAxisRange(minimum: 10, maximum: 0),
            series: const <ChartSeriesSpec>[
              ChartSeriesSpec(
                id: 'value',
                label: 'Value',
                valueColumnId: 'value',
              ),
            ],
          ),
        ),
        throwsA(
          isA<ChartDataException>().having(
            (error) => error.code,
            'code',
            ChartErrorCode.invalidRange,
          ),
        ),
      );
    });

    test('keeps partial query state explicit', () {
      final result = preparer.prepare(
        _batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
            QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
          ],
          rows: <List<TypedValue>>[
            <TypedValue>[const TextValue('a'), IntegerValue(1)],
          ],
          partial: true,
          warnings: const <String>['provider cap reached'],
        ),
        ChartSpec(
          kind: ChartKind.column,
          categoryColumnId: 'category',
          series: const <ChartSeriesSpec>[
            ChartSeriesSpec(
              id: 'value',
              label: 'Value',
              valueColumnId: 'value',
            ),
          ],
        ),
      );
      expect(result.state, ChartDataState.partial);
      expect(result.warnings, contains('provider cap reached'));
      expect(result.toVisualData().fields['state'], 'partial');
    });

    test(
      'null-only values are empty when complete and partial when incomplete',
      () {
        final spec = ChartSpec(
          kind: ChartKind.line,
          categoryColumnId: 'category',
          series: const <ChartSeriesSpec>[
            ChartSeriesSpec(
              id: 'value',
              label: 'Value',
              valueColumnId: 'value',
            ),
          ],
        );
        final columns = const <QueryColumn>[
          QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
          QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
        ];
        const nullOnlyRows = <List<TypedValue>>[
          <TypedValue>[TextValue('A'), NullValue()],
        ];

        final complete = preparer.prepare(
          _batch(columns: columns, rows: nullOnlyRows),
          spec,
        );
        expect(complete.state, ChartDataState.empty);
        expect(complete.toVisualData().fields['state'], 'empty');

        final partial = preparer.prepare(
          _batch(columns: columns, rows: nullOnlyRows, partial: true),
          spec,
        );
        expect(partial.state, ChartDataState.partial);
        expect(partial.toVisualData().fields['state'], 'partial');
        expect(
          partial.warnings,
          contains('Result is incomplete; more data may be available.'),
        );

        final continued = preparer.prepare(
          QueryBatch(
            partial: false,
            columns: columns,
            rows: nullOnlyRows,
            continuation: 'next-page',
          ),
          spec,
        );
        expect(continued.state, ChartDataState.partial);
        expect(continued.toVisualData().fields['state'], 'partial');
      },
    );

    test('does not label a partial empty page as a complete empty chart', () {
      final result = preparer.prepare(
        _batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
            QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[],
          partial: true,
        ),
        ChartSpec(
          kind: ChartKind.column,
          categoryColumnId: 'category',
          series: const <ChartSeriesSpec>[
            ChartSeriesSpec(
              id: 'value',
              label: 'Value',
              valueColumnId: 'value',
            ),
          ],
        ),
      );

      expect(result.state, ChartDataState.partial);
      expect(result.toVisualData().fields['state'], 'partial');
      expect(
        result.warnings,
        contains('Result is incomplete; more data may be available.'),
      );
    });

    test('a continuation cursor makes even an empty page incomplete', () {
      final result = preparer.prepare(
        QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
            QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[],
          continuation: 'opaque-next-page',
          partial: false,
        ),
        ChartSpec(
          kind: ChartKind.column,
          categoryColumnId: 'category',
          series: const <ChartSeriesSpec>[
            ChartSeriesSpec(
              id: 'value',
              label: 'Value',
              valueColumnId: 'value',
            ),
          ],
        ),
      );

      expect(result.state, ChartDataState.partial);
      expect(result.toVisualData().fields['state'], 'partial');
    });
  });
}
