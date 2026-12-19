import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/charts/chart_data_preparer.dart';
import 'package:dashboard_visualization_engine/src/charts/chart_spec.dart';
import 'package:dashboard_visualization_engine/src/charts/prepared_chart.dart';
import 'package:test/test.dart';

QueryBatch _batch({
  required List<QueryColumn> columns,
  required List<List<TypedValue>> rows,
}) =>
    QueryBatch(columns: columns, rows: rows, partial: false);

void main() {
  const preparer = ChartDataPreparer();

  group('chart data limits', () {
    test('accepts exactly 2000 points without sampling', () {
      final data = _batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
          QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
        ],
        rows: <List<TypedValue>>[
          for (var index = 0; index < 2000; index++)
            <TypedValue>[TextValue('c$index'), IntegerValue(index)],
        ],
      );

      final result = preparer.prepare(
        data,
        ChartSpec(
          kind: ChartKind.line,
          categoryColumnId: 'category',
          pointBudget: 2000,
          series: const <ChartSeriesSpec>[
            ChartSeriesSpec(
              id: 'value',
              label: 'Value',
              valueColumnId: 'value',
            ),
          ],
        ),
      );

      expect(result.series.single.points, hasLength(2000));
      expect(result.sourceRows, 2000);
    });

    test('rejects more than the declared 2000-point maximum', () {
      final data = _batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
          QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
        ],
        rows: <List<TypedValue>>[
          for (var index = 0; index < 2001; index++)
            <TypedValue>[TextValue('c$index'), IntegerValue(index)],
        ],
      );

      expect(
        () => preparer.prepare(
          data,
          ChartSpec(
            kind: ChartKind.line,
            categoryColumnId: 'category',
            pointBudget: 2000,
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

    test('rejects decimal exponent notation instead of coercing it', () {
      final data = _batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'category', name: 'Category', logicalType: 'text'),
          QueryColumn(id: 'value', name: 'Value', logicalType: 'decimal'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('A'), DecimalValue('1e3')],
        ],
      );

      expect(
        () => preparer.prepare(
          data,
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
        ),
        throwsA(
          isA<ChartDataException>().having(
            (error) => error.code,
            'code',
            ChartErrorCode.unsupportedValue,
          ),
        ),
      );
    });
  });
}
