import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../format/format_configuration.dart';
import 'matrix_projection_exception.dart';

enum MatrixAggregation { sum, count, minimum, maximum }

TypedValue aggregateMatrixValues(
  List<TypedValue> values,
  MatrixAggregation aggregation,
  FieldFormatKind formatKind,
) {
  final nonNull = values.where((value) => value is! NullValue).toList();
  if (aggregation == MatrixAggregation.count)
    return IntegerValue(nonNull.length);
  if (nonNull.isEmpty) return const NullValue();
  if (aggregation == MatrixAggregation.sum) {
    if (formatKind != FieldFormatKind.number &&
        formatKind != FieldFormatKind.currency) {
      throw const MatrixProjectionException(
        'Sum totals require numeric values.',
      );
    }
    return DecimalValue(_sumDecimals(nonNull));
  }
  if (aggregation == MatrixAggregation.minimum ||
      aggregation == MatrixAggregation.maximum) {
    if (formatKind == FieldFormatKind.currency) {
      throw const MatrixProjectionException(
        'Currency min/max needs conversion policy.',
      );
    }
    var result = nonNull.first;
    for (final value in nonNull.skip(1)) {
      final compared = _compare(value, result);
      if ((aggregation == MatrixAggregation.minimum && compared < 0) ||
          (aggregation == MatrixAggregation.maximum && compared > 0)) {
        result = value;
      }
    }
    return result;
  }
  throw const MatrixProjectionException('Unsupported matrix aggregation.');
}

int _compare(TypedValue left, TypedValue right) {
  if (left is IntegerValue || left is DecimalValue) {
    if (right is! IntegerValue && right is! DecimalValue) {
      throw const MatrixProjectionException(
        'Aggregation values have mixed types.',
      );
    }
    final a = _decimalParts(left);
    final b = _decimalParts(right);
    if (a.negative != b.negative) return a.negative ? -1 : 1;
    final scale = a.scale > b.scale ? a.scale : b.scale;
    final leftValue =
        BigInt.parse(a.digits) * BigInt.from(10).pow(scale - a.scale);
    final rightValue =
        BigInt.parse(b.digits) * BigInt.from(10).pow(scale - b.scale);
    final magnitude = leftValue.compareTo(rightValue);
    return a.negative ? -magnitude : magnitude;
  }
  if (left is TextValue && right is TextValue)
    return left.value.compareTo(right.value);
  if (left is DateTimeValue && right is DateTimeValue) {
    return left.value.compareTo(right.value);
  }
  if (left is DateOnlyValue && right is DateOnlyValue) {
    return left.compareTo(right);
  }
  if (left is TimeOnlyValue && right is TimeOnlyValue) {
    return left.compareTo(right);
  }
  throw const MatrixProjectionException(
    'Minimum/maximum values have unsupported types.',
  );
}

String _sumDecimals(List<TypedValue> values) {
  final parsed = values.map(_decimalParts).toList();
  final scale = parsed.fold<int>(
    0,
    (current, value) => current > value.scale ? current : value.scale,
  );
  var total = BigInt.zero;
  for (final value in parsed) {
    final magnitude =
        BigInt.parse(value.digits) * BigInt.from(10).pow(scale - value.scale);
    total += value.negative ? -magnitude : magnitude;
  }
  final negative = total.isNegative;
  final digits = total.abs().toString().padLeft(scale + 1, '0');
  if (scale == 0) return _boundedDecimal(negative ? '-' + digits : digits);
  final split = digits.length - scale;
  var fraction = digits.substring(split);
  while (fraction.endsWith('0')) {
    fraction = fraction.substring(0, fraction.length - 1);
  }
  final whole = digits.substring(0, split);
  final sign = negative && total != BigInt.zero ? '-' : '';
  return _boundedDecimal(
    sign + whole + (fraction.isEmpty ? '' : '.' + fraction),
  );
}

const _maxCanonicalDecimalCharacters = 512;

String _boundedDecimal(String value) {
  if (value.length > _maxCanonicalDecimalCharacters) {
    throw const MatrixProjectionException(
      'Matrix total exceeds the canonical decimal limit.',
    );
  }
  return value;
}

({String digits, int scale, bool negative}) _decimalParts(TypedValue value) {
  final text = switch (value) {
    IntegerValue(:final value) => value.toString(),
    DecimalValue(:final value) => value,
    _ => throw const MatrixProjectionException(
      'Aggregation values must be numeric.',
    ),
  };
  if (text.length > _maxCanonicalDecimalCharacters) {
    throw const MatrixProjectionException(
      'Decimal value exceeds the canonical character limit.',
    );
  }
  if (!RegExp(r'^[+-]?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(text)) {
    throw const MatrixProjectionException('Decimal value is not canonical.');
  }
  final negative = text.startsWith('-');
  final unsigned = text.startsWith('-') || text.startsWith('+')
      ? text.substring(1)
      : text;
  final split = unsigned.split('.');
  final digits = split.join();
  return (
    digits: digits,
    scale: split.length == 2 ? split.last.length : 0,
    negative: negative && RegExp('[1-9]').hasMatch(digits),
  );
}
