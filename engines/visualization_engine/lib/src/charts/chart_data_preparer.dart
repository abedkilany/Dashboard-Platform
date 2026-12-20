import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'chart_numeric.dart';
import 'chart_spec.dart';
import 'chart_validation.dart';
import 'prepared_chart.dart';

/// Converts a caller-verified bounded result into finite display coordinates.
///
/// This pure transformer cannot prove a batch is authorized or current. Its
/// production caller must enforce D03's frozen provenance and generation gate.
final class ChartDataPreparer {
  const ChartDataPreparer();

  PreparedChart prepare(QueryBatch batch, ChartSpec spec) {
    validateChartBatch(batch);
    if (batch.rows.length > spec.pointBudget) {
      throw ChartDataException(
        ChartErrorCode.pointBudgetExceeded,
        'Input has ${batch.rows.length} rows; the declared per-series '
        'point budget is ${spec.pointBudget}.',
      );
    }
    final categoryIndex = spec.categoryColumnId == null
        ? null
        : findChartColumn(batch.columns, spec.categoryColumnId!);
    final seriesIndexes = <ChartSeriesSpec, int>{
      for (final series in spec.series)
        series: findChartColumn(batch.columns, series.valueColumnId),
    };
    final preparedSeries = <ChartSeriesData>[];

    for (final seriesSpec in spec.series) {
      var points = <ChartDataPoint>[];
      for (var rowIndex = 0; rowIndex < batch.rows.length; rowIndex++) {
        final row = batch.rows[rowIndex];
        final value = row[seriesIndexes[seriesSpec]!];
        if (value is DecimalValue && value.value.length > 512 ||
            value is IntegerValue && value.value.toString().length > 512) {
          throw const ChartDataException(
            ChartErrorCode.oversizedNumeric,
            'A numeric source value exceeds the bounded display length.',
          );
        }
        final categoryValue = categoryIndex == null
            ? const TextValue('Value')
            : row[categoryIndex];
        final categoryLabel = chartCategoryLabel(categoryValue);
        if (categoryLabel.length > 512) {
          throw const ChartDataException(
            ChartErrorCode.oversizedCategory,
            'A chart category exceeds the bounded display label length.',
          );
        }
        points.add(
          ChartDataPoint(
            category: categoryLabel,
            categoryValue: categoryValue,
            sourceValue: value,
            value: projectChartNumber(value),
            sourceRow: rowIndex,
          ),
        );
      }

      if (_shouldSortDates(batch, spec, categoryIndex, points)) {
        final dateOnly =
            batch.columns[categoryIndex!].logicalType.toLowerCase() == 'date';
        if (points.any(
          (point) => dateOnly
              ? point.categoryValue is! DateOnlyValue
              : point.categoryValue is! DateTimeValue,
        )) {
          throw const ChartDataException(
            ChartErrorCode.unsupportedValue,
            'Date-typed categories must carry typed date values.',
          );
        }
        points.sort((left, right) {
          final result = dateOnly
              ? (left.categoryValue as DateOnlyValue).compareTo(
                  right.categoryValue as DateOnlyValue,
                )
              : (left.categoryValue as DateTimeValue).value.compareTo(
                  (right.categoryValue as DateTimeValue).value,
                );
          return result == 0
              ? left.sourceRow.compareTo(right.sourceRow)
              : result;
        });
      }

      if (points.length > spec.pointBudget) {
        throw ChartDataException(
          ChartErrorCode.pointBudgetExceeded,
          'Series ${seriesSpec.label} has ${points.length} rows; '
          'the declared point budget is ${spec.pointBudget}.',
        );
      }
      preparedSeries.add(ChartSeriesData(spec: seriesSpec, points: points));
    }

    validateChartKind(spec, preparedSeries);
    final incomplete = batch.partial || batch.continuation != null;
    final hasPoint = preparedSeries.any(
      (series) => series.points.any((point) => point.value != null),
    );
    final isPie = spec.kind == ChartKind.pie || spec.kind == ChartKind.donut;
    final state = incomplete
        ? ChartDataState.partial
        : !hasPoint || isPie && !pieHasPositiveValue(preparedSeries)
        ? ChartDataState.empty
        : ChartDataState.ready;
    final warnings = <String>[...batch.warnings];
    if (incomplete &&
        warnings.length < 32 &&
        !warnings.contains(
          'Result is incomplete; more data may be available.',
        )) {
      warnings.add('Result is incomplete; more data may be available.');
    }
    return PreparedChart(
      spec: spec,
      series: preparedSeries,
      state: state,
      warnings: warnings,
      sourceRows: batch.rows.length,
    );
  }

  static bool _shouldSortDates(
    QueryBatch batch,
    ChartSpec spec,
    int? categoryIndex,
    List<ChartDataPoint> points,
  ) =>
      categoryIndex != null &&
      spec.kind != ChartKind.pie &&
      spec.kind != ChartKind.donut &&
      spec.kind != ChartKind.gauge &&
      points.isNotEmpty &&
      batch.columns[categoryIndex].logicalType.toLowerCase().contains('date');
}
