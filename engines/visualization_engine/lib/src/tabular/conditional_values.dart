import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'conditional_rule_exception.dart';

int compareTypedValues(TypedValue left, TypedValue right) {
  if (left is NullValue || right is NullValue) {
    throw const ConditionalRuleException(
      'Null values require isNull/isNotNull.',
    );
  }
  if (_isNumeric(left) && _isNumeric(right)) {
    return _compareDecimal(_numericText(left), _numericText(right));
  }
  if (left is TextValue && right is TextValue) {
    return left.value.compareTo(right.value);
  }
  if (left is BooleanValue && right is BooleanValue) {
    return left.value == right.value ? 0 : (left.value ? 1 : -1);
  }
  if (left is DateTimeValue && right is DateTimeValue) {
    return left.value.compareTo(right.value);
  }
  if (left is DateOnlyValue && right is DateOnlyValue) {
    return left.compareTo(right);
  }
  if (left is TimeOnlyValue && right is TimeOnlyValue) {
    return left.compareTo(right);
  }
  throw const ConditionalRuleException(
    'Threshold and cell value types are incompatible.',
  );
}

bool _isNumeric(TypedValue value) =>
    value is IntegerValue || value is DecimalValue;

String _numericText(TypedValue value) => switch (value) {
  IntegerValue(:final value) => value.toString(),
  DecimalValue(:final value) => value,
  _ => throw const ConditionalRuleException('Value is not numeric.'),
};

int _compareDecimal(String left, String right) {
  final a = _parseDecimal(left);
  final b = _parseDecimal(right);
  if (a.negative != b.negative) return a.negative ? -1 : 1;
  final wholeComparison = a.whole.length.compareTo(b.whole.length) != 0
      ? a.whole.length.compareTo(b.whole.length)
      : a.whole.compareTo(b.whole);
  final width = a.fraction.length > b.fraction.length
      ? a.fraction.length
      : b.fraction.length;
  final fractionComparison = a.fraction
      .padRight(width, '0')
      .compareTo(b.fraction.padRight(width, '0'));
  final comparison = wholeComparison != 0
      ? wholeComparison
      : fractionComparison;
  return a.negative ? -comparison : comparison;
}

({String whole, String fraction, bool negative}) _parseDecimal(String value) {
  if (value.length > 512) {
    throw const ConditionalRuleException(
      'Decimal value exceeds 512 characters.',
    );
  }
  if (!RegExp(r'^[+-]?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(value)) {
    throw const ConditionalRuleException('Decimal value is not canonical.');
  }
  final unsigned = value.startsWith('-') || value.startsWith('+')
      ? value.substring(1)
      : value;
  final parts = unsigned.split('.');
  final whole = parts.first;
  final fraction = parts.length == 2 ? parts.last : '';
  final isZero =
      whole.replaceAll('0', '').isEmpty && fraction.replaceAll('0', '').isEmpty;
  return (
    whole: whole,
    fraction: fraction,
    negative: value.startsWith('-') && !isZero,
  );
}
