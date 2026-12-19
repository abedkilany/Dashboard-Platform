import 'dart:math' as math;

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'chart_spec.dart';
import 'prepared_chart.dart';

double? projectChartNumber(TypedValue value) {
  switch (value) {
    case NullValue():
      return null;
    case IntegerValue(:final value):
      final projected = value.toDouble();
      if (!projected.isFinite) {
        throw const ChartDataException(
          ChartErrorCode.nonFiniteValue,
          'A bound integer exceeds the finite chart projection range.',
        );
      }
      return projected;
    case DecimalValue(:final value):
      if (!RegExp(r'^-?(?:0|[1-9]\d*)(?:\.\d+)?$').hasMatch(value)) {
        throw const ChartDataException(
          ChartErrorCode.unsupportedValue,
          'A chart decimal must use bounded canonical fixed-point notation.',
        );
      }
      final projected = double.tryParse(value);
      if (projected == null) {
        throw const ChartDataException(
          ChartErrorCode.unsupportedValue,
          'A bound decimal is not a valid numeric value.',
        );
      }
      if (!projected.isFinite) {
        throw const ChartDataException(
          ChartErrorCode.nonFiniteValue,
          'A chart cannot plot a non-finite numeric value.',
        );
      }
      if (projected == 0 && RegExp('[1-9]').hasMatch(value)) {
        throw const ChartDataException(
          ChartErrorCode.nonFiniteValue,
          'A nonzero decimal is below the chart projection range.',
        );
      }
      return projected;
    default:
      throw const ChartDataException(
        ChartErrorCode.unsupportedValue,
        'Chart values must be integer, decimal, or explicit null.',
      );
  }
}

String chartCategoryLabel(TypedValue value) => switch (value) {
  NullValue() => '(Blank)',
  BooleanValue(:final value) => value ? 'True' : 'False',
  IntegerValue(:final value) => value.toString(),
  DecimalValue(:final value) => value,
  TextValue(:final value) => value,
  DateTimeValue(:final value) => value.toIso8601String(),
  DateOnlyValue(:final value) => value,
  TimeOnlyValue(:final value) => value,
  BinaryValue() => throw const ChartDataException(
    ChartErrorCode.unsupportedValue,
    'Binary values cannot be used as chart categories.',
  ),
};

/// Plot ranges include zero for bar/column charts, preserving negative values.
({double minimum, double maximum}) chartValueRange(
  Iterable<double> values, {
  ChartAxisRange? configured,
  bool includeZero = false,
}) {
  final finite = values.where((value) => value.isFinite).toList();
  if (finite.isEmpty) return (minimum: 0, maximum: 1);
  final dataMinimum = finite.reduce(math.min);
  final dataMaximum = finite.reduce(math.max);
  var minimum = configured?.minimum ?? dataMinimum;
  var maximum = configured?.maximum ?? dataMaximum;
  if (minimum > maximum) {
    throw const ChartDataException(
      ChartErrorCode.invalidRange,
      'Configured range does not contain an increasing value interval.',
    );
  }
  if (includeZero) {
    minimum = math.min(minimum, 0);
    maximum = math.max(maximum, 0);
  }
  if (minimum == maximum) {
    final padding = minimum == 0 ? 1 : minimum.abs() * 0.1;
    minimum -= padding;
    maximum += padding;
  }
  return (minimum: minimum, maximum: maximum);
}
