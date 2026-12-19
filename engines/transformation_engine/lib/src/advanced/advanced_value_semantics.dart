import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_operator_specs.dart';

abstract final class AdvancedValueSemantics {
  static String aggregateType(GroupAggregateSpec aggregate) =>
      switch (aggregate.operation) {
        'countRows' || 'countValues' || 'countListItems' => 'integer',
        _ => aggregate.output.logicalType,
      };

  static TypedValue aggregateValues(
    List<TypedValue> values,
    String? operation,
  ) {
    if (operation == 'countValues') {
      return IntegerValue(values.where((value) => value is! NullValue).length);
    }
    final present = values.where((value) => value is! NullValue).toList();
    if (present.isEmpty) return const NullValue();
    if (operation == 'sum') return sumValues(present);
    if (operation == 'min' || operation == 'max') {
      present.sort(compareValues);
      return operation == 'min' ? present.first : present.last;
    }
    if (values.length == 1) return values.first;
    valueFail(
      'D04_PIVOT_DUPLICATE_CELL',
      'Pivot contains an ambiguous duplicate cell.',
    );
  }

  static TypedValue sumValues(List<TypedValue> values) {
    if (values.every((value) => value is IntegerValue)) {
      var sum = BigInt.zero;
      for (final value in values.cast<IntegerValue>()) {
        sum += BigInt.from(value.value);
      }
      final maxInt = BigInt.from(0x7fffffffffffffff);
      final minInt = -maxInt - BigInt.one;
      if (sum > maxInt || sum < minInt) {
        valueFail(
          'D04_DECIMAL_INVALID',
          'Integer sum exceeds the supported range.',
        );
      }
      return IntegerValue(sum.toInt());
    }
    var scale = 0;
    final parts = values.map((value) => decimalValue(value)).toList();
    for (final value in parts) {
      scale = value.scale > scale ? value.scale : scale;
    }
    var sum = BigInt.zero;
    for (final value in parts) {
      sum += value.coefficient * BigInt.from(10).pow(scale - value.scale);
    }
    return DecimalValue(formatDecimal(sum, scale));
  }

  static DecimalParts decimalValue(TypedValue value) {
    if (value is IntegerValue) {
      final integer = BigInt.from(value.value);
      return DecimalParts(integer, 0);
    }
    if (value is! DecimalValue) {
      valueFail(
        'D04_TYPE_MISMATCH',
        'Numeric operation received a non-numeric value.',
      );
    }
    if (value.value.length > 1024) {
      valueFail(
        'D04_DECIMAL_INVALID',
        'Decimal precision exceeds the supported limit.',
      );
    }
    final match = RegExp(r'^(-?)(0|[1-9][0-9]*)(?:\.([0-9]+))?$')
        .firstMatch(value.value);
    if (match == null)
      valueFail('D04_DECIMAL_INVALID', 'Decimal value is not canonical.');
    final fraction = match.group(3) ?? '';
    var coefficient = BigInt.parse(
      '${match.group(1)}${match.group(2)}$fraction',
    );
    if (match.group(1) == '-' && coefficient == BigInt.zero)
      coefficient = BigInt.zero;
    final parts = DecimalParts(coefficient, fraction.length);
    if (formatDecimal(parts.coefficient, parts.scale) != value.value) {
      valueFail(
        'D04_DECIMAL_INVALID',
        'Decimal value is not in canonical form.',
      );
    }
    return parts;
  }

  static String canonicalDecimal(DecimalParts value) =>
      formatDecimal(value.coefficient, value.scale);

  static String formatDecimal(BigInt coefficient, int scale) {
    if (scale == 0) return coefficient.toString();
    final negative = coefficient.isNegative;
    var digits = coefficient.abs().toString().padLeft(scale + 1, '0');
    final split = digits.length - scale;
    var whole = digits.substring(0, split);
    var fraction = digits.substring(split).replaceFirst(RegExp(r'0+$'), '');
    if (fraction.isEmpty) return '${negative ? '-' : ''}$whole';
    if (whole.isEmpty) whole = '0';
    return '${negative ? '-' : ''}$whole.$fraction';
  }

  static int compareRows(List<TypedValue> left, List<TypedValue> right) {
    for (var index = 0; index < left.length; index++) {
      final result = compareValues(left[index], right[index]);
      if (result != 0) return result;
    }
    return 0;
  }

  static int compareValues(TypedValue left, TypedValue right) {
    if (left is NullValue || right is NullValue) {
      if (left is NullValue && right is NullValue) return 0;
      return left is NullValue ? -1 : 1;
    }
    if ((left is IntegerValue || left is DecimalValue) &&
        (right is IntegerValue || right is DecimalValue)) {
      final a = decimalValue(left);
      final b = decimalValue(right);
      final scale = a.scale > b.scale ? a.scale : b.scale;
      final aValue = a.coefficient * BigInt.from(10).pow(scale - a.scale);
      final bValue = b.coefficient * BigInt.from(10).pow(scale - b.scale);
      return aValue.compareTo(bValue);
    }
    if (left is BooleanValue && right is BooleanValue)
      return left.value == right.value ? 0 : (left.value ? 1 : -1);
    if (left is TextValue && right is TextValue)
      return left.value.compareTo(right.value);
    if (left is DateTimeValue && right is DateTimeValue) {
      return left.value.toUtc().compareTo(right.value.toUtc());
    }
    if (left is DateOnlyValue && right is DateOnlyValue) {
      return left.compareTo(right);
    }
    if (left is TimeOnlyValue && right is TimeOnlyValue) {
      return left.compareTo(right);
    }
    if (left is BinaryValue && right is BinaryValue) {
      final length = left.value.length < right.value.length
          ? left.value.length
          : right.value.length;
      for (var index = 0; index < length; index++) {
        final result = left.value[index].compareTo(right.value[index]);
        if (result != 0) return result;
      }
      return left.value.length.compareTo(right.value.length);
    }
    if (left.runtimeType != right.runtimeType) {
      valueFail('D04_TYPE_MISMATCH', 'Values are not comparable.');
    }
    return valueIdentity(left).compareTo(valueIdentity(right));
  }

  static String valueIdentity(TypedValue value) => switch (value) {
    NullValue() => 'null',
    BooleanValue(:final value) => 'bool:$value',
    IntegerValue(:final value) => 'integer:$value',
    DecimalValue() => 'decimal:${canonicalDecimal(decimalValue(value))}',
    TextValue(:final value) => 'text:$value',
    DateTimeValue(:final value) =>
      'datetime:${value.toUtc().toIso8601String()}',
    DateOnlyValue(:final value) => 'date:$value',
    TimeOnlyValue(:final value) => 'time:${value.nanosecondsSinceMidnight}',
    BinaryValue(:final value) => 'binary:${base64Url.encode(value)}',
  };

  static String displayValue(TypedValue value) => switch (value) {
    NullValue() => '(null)',
    BooleanValue(:final value) => value.toString(),
    IntegerValue(:final value) => value.toString(),
    DecimalValue() => canonicalDecimal(decimalValue(value)),
    TextValue(:final value) => value,
    DateTimeValue(:final value) => value.toUtc().toIso8601String(),
    DateOnlyValue(:final value) => value,
    TimeOnlyValue(:final value) => value,
    BinaryValue(:final value) => base64Url.encode(value),
  };

  static Never valueFail(String code, String message) =>
      throw AdvancedValueProblem(code, message);
}

final class AdvancedValueProblem implements Exception {
  const AdvancedValueProblem(this.code, this.message);
  final String code;
  final String message;
}

final class DecimalParts {
  const DecimalParts(this.coefficient, this.scale);
  final BigInt coefficient;
  final int scale;
}
