import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'chart_spec.dart';
import 'prepared_chart.dart';

int findChartColumn(List<QueryColumn> columns, String columnId) {
  final matches = <int>[];
  for (var index = 0; index < columns.length; index++) {
    if (columns[index].id == columnId) matches.add(index);
  }
  if (matches.isEmpty) {
    throw const ChartDataException(
      ChartErrorCode.missingColumn,
      'No result column matches the binding.',
    );
  }
  if (matches.length != 1) {
    throw const ChartDataException(
      ChartErrorCode.duplicateColumn,
      'A bound column identifier occurs more than once.',
    );
  }
  return matches.single;
}

void validateChartBatch(QueryBatch batch) {
  if (batch.warnings.length > 32 ||
      batch.warnings.any(
        (warning) => warning.isEmpty || warning.length > 256,
      )) {
    throw const ChartDataException(
      ChartErrorCode.malformedBatch,
      'Result warnings exceed the bounded safe warning contract.',
    );
  }
  for (var index = 0; index < batch.rows.length; index++) {
    if (batch.rows[index].length != batch.columns.length) {
      throw ChartDataException(
        ChartErrorCode.malformedBatch,
        'Result row $index does not match the declared column count.',
      );
    }
  }
}

void validateChartKind(ChartSpec spec, List<ChartSeriesData> series) {
  if (spec.kind != ChartKind.combo &&
      (spec.secondaryRange != null ||
          spec.series.any((entry) => entry.axis == ChartAxis.secondary))) {
    throw const ChartDataException(
      ChartErrorCode.invalidCombo,
      'Secondary axes are supported only by combo charts.',
    );
  }
  if ((spec.kind == ChartKind.pie ||
          spec.kind == ChartKind.donut ||
          spec.kind == ChartKind.gauge) &&
      (spec.primaryRange != null || spec.secondaryRange != null)) {
    throw const ChartDataException(
      ChartErrorCode.invalidRange,
      'Axis ranges are supported only by Cartesian charts.',
    );
  }
  if (spec.kind != ChartKind.gauge &&
      (spec.gaugeMinimum != null ||
          spec.gaugeMaximum != null ||
          spec.gaugeTarget != null)) {
    throw const ChartDataException(
      ChartErrorCode.invalidRange,
      'Gauge bounds are valid only for gauge charts.',
    );
  }
  if (spec.kind == ChartKind.pie || spec.kind == ChartKind.donut) {
    final values = series.single.points
        .map((point) => point.value)
        .whereType<double>();
    if (values.any((value) => value < 0)) {
      throw const ChartDataException(
        ChartErrorCode.invalidPieValue,
        'Pie and donut charts require nonnegative values.',
      );
    }
  } else if (spec.kind == ChartKind.gauge) {
    _validateGauge(spec, series.single);
  } else if (spec.kind == ChartKind.combo) {
    _validateCombo(spec);
  }
  validateChartRanges(spec);
}

void _validateGauge(ChartSpec spec, ChartSeriesData series) {
  final minimum = spec.gaugeMinimum;
  final maximum = spec.gaugeMaximum;
  final target = spec.gaugeTarget;
  if (minimum == null ||
      maximum == null ||
      !minimum.isFinite ||
      !maximum.isFinite ||
      minimum >= maximum ||
      (target != null &&
          (!target.isFinite || target < minimum || target > maximum))) {
    throw const ChartDataException(
      ChartErrorCode.invalidRange,
      'Gauge bounds must be finite, increasing, with an in-range target.',
    );
  }
  if (series.points.isEmpty) return;
  if (series.points.length != 1) {
    throw const ChartDataException(
      ChartErrorCode.invalidGaugeValue,
      'A gauge requires exactly one bounded result row.',
    );
  }
  final value = series.points.single.value;
  if (value != null && (value < minimum || value > maximum)) {
    throw const ChartDataException(
      ChartErrorCode.invalidGaugeValue,
      'Gauge value is outside the configured range.',
    );
  }
}

void _validateCombo(ChartSpec spec) {
  final secondaryCount = spec.series
      .where((entry) => entry.axis == ChartAxis.secondary)
      .length;
  if (secondaryCount > 0 && spec.secondaryRange == null) {
    throw const ChartDataException(
      ChartErrorCode.invalidCombo,
      'A secondary series requires an explicit secondary range.',
    );
  }
  if (secondaryCount == 0 && spec.secondaryRange != null) {
    throw const ChartDataException(
      ChartErrorCode.invalidCombo,
      'A secondary range requires at least one secondary series.',
    );
  }
  if (spec.series.any(
    (entry) =>
        entry.kind == ChartSeriesKind.bar ||
        (entry.axis == ChartAxis.secondary &&
            entry.kind == ChartSeriesKind.area),
  )) {
    throw const ChartDataException(
      ChartErrorCode.invalidCombo,
      'Combo charts support vertical columns/lines/primary areas; '
      'horizontal bars and secondary areas are not supported.',
    );
  }
}

void validateChartRanges(ChartSpec spec) {
  for (final range in <ChartAxisRange?>[
    spec.primaryRange,
    spec.secondaryRange,
  ]) {
    if (range == null) continue;
    final lower = range.minimum;
    final upper = range.maximum;
    if ((lower != null && !lower.isFinite) ||
        (upper != null && !upper.isFinite) ||
        (lower != null && upper != null && lower >= upper)) {
      throw const ChartDataException(
        ChartErrorCode.invalidRange,
        'Axis bounds must be finite and increasing.',
      );
    }
  }
}

bool pieHasPositiveValue(List<ChartSeriesData> series) =>
    series.single.points.any(_isPositiveSourceValue);

bool _isPositiveSourceValue(ChartDataPoint point) =>
    switch (point.sourceValue) {
      NullValue() => false,
      IntegerValue(:final value) => value > 0,
      DecimalValue(:final value) => _decimalHasNonZeroDigit(value),
      _ => false,
    };

bool _decimalHasNonZeroDigit(String value) {
  final unsigned = value.startsWith('-') || value.startsWith('+')
      ? value.substring(1)
      : value;
  if (!RegExp(r'^\d*(?:\.\d*)?$').hasMatch(unsigned)) return true;
  return unsigned.replaceAll('.', '').contains(RegExp('[1-9]'));
}
