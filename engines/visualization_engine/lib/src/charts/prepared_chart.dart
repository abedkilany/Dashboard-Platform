import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'chart_spec.dart';

enum ChartDataState { ready, empty, partial }

enum ChartErrorCode {
  missingColumn,
  duplicateColumn,
  malformedBatch,
  unsupportedValue,
  nonFiniteValue,
  invalidRange,
  invalidPieValue,
  invalidGaugeValue,
  invalidCombo,
  pointBudgetExceeded,
  oversizedCategory,
  oversizedNumeric,
}

final class ChartDataException implements Exception {
  const ChartDataException(this.code, this.message);

  final ChartErrorCode code;
  final String message;

  @override
  String toString() => 'ChartDataException(${code.name}: $message)';
}

/// One plot point. [sourceValue] preserves exact decimal/text/date source data;
/// [value] is a finite display projection and can be null for a source null.
final class ChartDataPoint {
  const ChartDataPoint({
    required this.category,
    required this.categoryValue,
    required this.sourceValue,
    required this.value,
    required this.sourceRow,
  });

  final String category;
  final TypedValue categoryValue;
  final TypedValue sourceValue;
  final double? value;
  final int sourceRow;

  /// A safe, display-only representation retaining decimal source precision.
  String? get displayValue => switch (sourceValue) {
    NullValue() => null,
    IntegerValue(:final value) => value.toString(),
    DecimalValue(:final value) => value,
    _ => null,
  };
}

final class ChartSeriesData {
  ChartSeriesData({required this.spec, required List<ChartDataPoint> points})
    : points = List<ChartDataPoint>.unmodifiable(points);

  final ChartSeriesSpec spec;
  final List<ChartDataPoint> points;
}

final class PreparedChart {
  PreparedChart({
    required this.spec,
    required List<ChartSeriesData> series,
    required this.state,
    required List<String> warnings,
    required this.sourceRows,
  }) : series = List<ChartSeriesData>.unmodifiable(series),
       warnings = List<String>.unmodifiable(warnings);

  final ChartSpec spec;
  final List<ChartSeriesData> series;
  final ChartDataState state;
  final List<String> warnings;
  final int sourceRows;

  String get semanticsLabel {
    final names = series.map((entry) => entry.spec.label).join(', ');
    final stateText = switch (state) {
      ChartDataState.ready => 'ready',
      ChartDataState.empty => 'empty',
      ChartDataState.partial => 'partial',
    };
    return '${spec.kind.name} chart, $stateText, series: $names, '
        '${series.fold<int>(0, (sum, item) => sum + item.points.length)} points.';
  }

  /// Maps only the already-bound chart fields into the proposed public
  /// VisualData payload. It does not add source rows or compute aggregates.
  VisualData toVisualData() => VisualData(
    schemaVersion: 1,
    fields: <String, Object?>{
      'chartSchema': 1,
      'kind': spec.kind.name,
      'state': state.name,
      'series': <Map<String, Object?>>[
        for (final entry in series)
          <String, Object?>{
            'id': entry.spec.id,
            'label': entry.spec.label,
            'renderKind': entry.spec.kind?.name ?? spec.kind.name,
            'axis': entry.spec.axis.name,
            'points': <Map<String, Object?>>[
              for (final point in entry.points)
                <String, Object?>{
                  'category': point.category,
                  'value': point.value,
                  'displayValue': point.displayValue,
                  'sourceRow': point.sourceRow,
                },
            ],
          },
      ],
      'options': <String, Object?>{
        'primaryRange': _rangeToFields(spec.primaryRange),
        'secondaryRange': _rangeToFields(spec.secondaryRange),
        'gaugeMinimum': spec.gaugeMinimum,
        'gaugeMaximum': spec.gaugeMaximum,
        'gaugeTarget': spec.gaugeTarget,
      },
      'warnings': warnings,
    },
  );

  static Map<String, Object?>? _rangeToFields(ChartAxisRange? range) =>
      range == null
      ? null
      : <String, Object?>{'minimum': range.minimum, 'maximum': range.maximum};
}
