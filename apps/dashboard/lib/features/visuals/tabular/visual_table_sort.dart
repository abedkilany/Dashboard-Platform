import 'package:dashboard_contracts/dashboard_contracts.dart';

int compareVisualValues(TypedValue left, TypedValue right) {
  if (left is NullValue || right is NullValue) {
    if (left is NullValue && right is NullValue) return 0;
    return left is NullValue ? 1 : -1;
  }
  if (_isNumeric(left) && _isNumeric(right)) {
    return _compareDecimal(_numericValue(left), _numericValue(right));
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
  throw const FormatException('Column contains incompatible sort values.');
}

bool _isNumeric(TypedValue value) =>
    value is IntegerValue || value is DecimalValue;

String _numericValue(TypedValue value) => switch (value) {
  IntegerValue(:final value) => value.toString(),
  DecimalValue(:final value) => value,
  _ => throw const FormatException('Value is not numeric.'),
};

int _compareDecimal(String left, String right) {
  final a = _decimal(left);
  final b = _decimal(right);
  if (a.negative != b.negative) return a.negative ? -1 : 1;
  final whole = a.whole.length != b.whole.length
      ? a.whole.length.compareTo(b.whole.length)
      : a.whole.compareTo(b.whole);
  final width = a.fraction.length > b.fraction.length
      ? a.fraction.length
      : b.fraction.length;
  final fraction = a.fraction
      .padRight(width, '0')
      .compareTo(b.fraction.padRight(width, '0'));
  final magnitude = whole != 0 ? whole : fraction;
  return a.negative ? -magnitude : magnitude;
}

({String whole, String fraction, bool negative}) _decimal(String value) {
  if (!RegExp(r'^[+-]?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(value)) {
    throw const FormatException('Decimal sort value is not canonical.');
  }
  final unsigned = value.startsWith('-') || value.startsWith('+')
      ? value.substring(1)
      : value;
  final parts = unsigned.split('.');
  final fraction = parts.length == 2 ? parts.last : '';
  final zero =
      parts.first.replaceAll('0', '').isEmpty &&
      fraction.replaceAll('0', '').isEmpty;
  return (
    whole: parts.first,
    fraction: fraction,
    negative: value.startsWith('-') && !zero,
  );
}
