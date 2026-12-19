import 'package:dashboard_contracts/dashboard_contracts.dart';

const advancedTooltipTextLimit = 120;

/// Formats only already-authorized projected values for the advanced tooltip.
String formatAdvancedTooltipTypedValue(TypedValue value) => switch (value) {
  NullValue() => '(blank)',
  BooleanValue(:final value) => value.toString(),
  IntegerValue(:final value) => value.toString(),
  DecimalValue(:final value) => _bounded(value),
  TextValue(:final value) => _bounded(value),
  DateTimeValue(:final value) => _bounded(value.toIso8601String()),
  DateOnlyValue(:final value) => _bounded(value),
  TimeOnlyValue(:final value) => _bounded(value),
  BinaryValue() => '[binary]',
};

String formatAdvancedTooltipScalar(Object value) {
  if (value is String) return _bounded(value);
  if (value is num && value.isFinite) return value.toString();
  return '';
}

String _bounded(String value) => value.length <= advancedTooltipTextLimit
    ? value
    : value.substring(0, advancedTooltipTextLimit - 3) + '...';
