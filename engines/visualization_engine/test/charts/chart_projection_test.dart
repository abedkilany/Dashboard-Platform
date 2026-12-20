import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/charts/chart_data_preparer.dart';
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
    test('sorts typed date categories stably and preserves null gaps', () {
      final data = _batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'period', name: 'Period', logicalType: 'datetime'),
          QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
        ],
        rows: <List<TypedValue>>[
          <TypedValue>[
            DateTimeValue(DateTime.utc(2025, 2)),
            const DecimalValue('8.20'),
          ],
          <TypedValue>[DateTimeValue(DateTime.utc(2025, 1)), const NullValue()],
          <TypedValue>[
            DateTimeValue(DateTime.utc(2025, 1)),
            const DecimalValue('0'),
          ],
        ],
      );
      final result = preparer.prepare(
        data,
        ChartSpec(
          kind: ChartKind.line,
          categoryColumnId: 'period',
          series: const <ChartSeriesSpec>[
            ChartSeriesSpec(
              id: 'amount',
              label: 'Amount',
              valueColumnId: 'amount',
            ),
          ],
        ),
      );

      final points = result.series.single.points;
      expect(points.map((point) => point.sourceRow), <int>[1, 2, 0]);
      expect(points.map((point) => point.value), <double?>[null, 0, 8.2]);
      expect(result.state, ChartDataState.ready);
      expect(result.toVisualData().fields['chartSchema'], 1);
    });

    test('projects an area series while preserving explicit null gaps', () {
      final result = preparer.prepare(
        _batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
            QueryColumn(id: 'value', name: 'Value', logicalType: 'decimal'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('A'), DecimalValue('2.5')],
            <TypedValue>[TextValue('B'), NullValue()],
          ],
        ),
        ChartSpec(
          kind: ChartKind.area,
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

      expect(result.series.single.points.map((point) => point.value), [
        2.5,
        null,
      ]);
      expect(result.state, ChartDataState.ready);
    });

    test('rejects a missing bound column instead of widening the result', () {
      final data = _batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
        ],
        rows: <List<TypedValue>>[
          <TypedValue>[IntegerValue(1)],
        ],
      );

      expect(
        () => preparer.prepare(
          data,
          ChartSpec(
            kind: ChartKind.column,
            categoryColumnId: 'missing',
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
            ChartErrorCode.missingColumn,
          ),
        ),
      );
    });

    test('projects column values without changing signed source values', () {
      final result = preparer.prepare(
        _batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
            QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('Loss'), IntegerValue(-2)],
            <TypedValue>[TextValue('Zero'), IntegerValue(0)],
            <TypedValue>[TextValue('Gain'), IntegerValue(3)],
          ],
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

      expect(result.series.single.points.map((point) => point.value), <double?>[
        -2,
        0,
        3,
      ]);
    });

    test('retains canonical decimal text while projecting finite geometry', () {
      final result = preparer.prepare(
        _batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
            QueryColumn(id: 'value', name: 'Value', logicalType: 'decimal'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('A'), DecimalValue('0.10')],
          ],
        ),
        ChartSpec(
          kind: ChartKind.line,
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
      final point = result.series.single.points.single;

      expect(
        point.sourceValue,
        isA<DecimalValue>().having((value) => value.value, 'value', '0.10'),
      );
      expect(point.displayValue, '0.10');
      expect(point.value, 0.1);
    });

    test('rejects pie negatives and keeps all-zero slices empty', () {
      final columns = const <QueryColumn>[
        QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
        QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
      ];
      final spec = ChartSpec(
        kind: ChartKind.pie,
        categoryColumnId: 'category',
        series: const <ChartSeriesSpec>[
          ChartSeriesSpec(
            id: 'amount',
            label: 'Amount',
            valueColumnId: 'value',
          ),
        ],
      );

      expect(
        () => preparer.prepare(
          _batch(
            columns: columns,
            rows: <List<TypedValue>>[
              <TypedValue>[const TextValue('loss'), IntegerValue(-1)],
            ],
          ),
          spec,
        ),
        throwsA(
          isA<ChartDataException>().having(
            (error) => error.code,
            'code',
            ChartErrorCode.invalidPieValue,
          ),
        ),
      );

      final zero = preparer.prepare(
        _batch(
          columns: columns,
          rows: <List<TypedValue>>[
            <TypedValue>[const TextValue('a'), IntegerValue(0)],
            <TypedValue>[const TextValue('b'), IntegerValue(0)],
          ],
        ),
        spec,
      );
      expect(zero.state, ChartDataState.empty);
      expect(zero.series.single.points, hasLength(2));
    });

    test('applies pie value rules to donut charts', () {
      final spec = ChartSpec(
        kind: ChartKind.donut,
        categoryColumnId: 'category',
        series: const <ChartSeriesSpec>[
          ChartSeriesSpec(
            id: 'amount',
            label: 'Amount',
            valueColumnId: 'value',
          ),
        ],
      );
      const columns = <QueryColumn>[
        QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
        QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
      ];

      final zero = preparer.prepare(
        _batch(
          columns: columns,
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('A'), IntegerValue(0)],
          ],
        ),
        spec,
      );
      expect(zero.state, ChartDataState.empty);

      expect(
        () => preparer.prepare(
          _batch(
            columns: columns,
            rows: const <List<TypedValue>>[
              <TypedValue>[TextValue('A'), IntegerValue(-1)],
            ],
          ),
          spec,
        ),
        throwsA(
          isA<ChartDataException>().having(
            (error) => error.code,
            'code',
            ChartErrorCode.invalidPieValue,
          ),
        ),
      );
    });

    test('rejects point-budget overflow without sampling or truncation', () {
      final data = _batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
          QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
        ],
        rows: <List<TypedValue>>[
          for (var index = 0; index < 3; index++)
            <TypedValue>[TextValue('c$index'), IntegerValue(index)],
        ],
      );

      expect(
        () => preparer.prepare(
          data,
          ChartSpec(
            kind: ChartKind.bar,
            categoryColumnId: 'category',
            pointBudget: 2,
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
            ChartErrorCode.pointBudgetExceeded,
          ),
        ),
      );
    });
  });
}
