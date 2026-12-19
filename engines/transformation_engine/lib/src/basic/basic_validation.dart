import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_decimal.dart';
import 'basic_types.dart';

abstract final class BasicValidation {
  static const int maxArgumentItems = 256;
  static final BigInt _maxPortableInteger = BigInt.from(9007199254740991);

  static ExecutionBudget checkInput(
    QueryBatch input,
    OperationContext context,
  ) {
    _checkActive(context);
    final budget = context.budget;
    if (budget == null || budget.maxRows <= 0 || budget.maxBytes <= 0) {
      throw const BasicOperatorFailure('budget_required');
    }
    if (input.rows.length > budget.maxRows) {
      throw const BasicOperatorFailure('budget_exceeded');
    }
    if (input.columns.isEmpty || input.columns.length > maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_batch');
    }
    final indexes = columnIndexes(input.columns);
    if (indexes.length != input.columns.length) {
      throw const BasicOperatorFailure('duplicate_column');
    }
    var bytes = 0;
    for (final column in input.columns) {
      if (column.id.length > budget.maxBytes ||
          column.name.length > budget.maxBytes) {
        throw const BasicOperatorFailure('budget_exceeded');
      }
      bytes += utf8.encode(column.id).length + utf8.encode(column.name).length;
      if (bytes > budget.maxBytes) {
        throw const BasicOperatorFailure('budget_exceeded');
      }
    }
    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) _checkActive(context);
      final row = input.rows[rowIndex];
      if (row.length != input.columns.length) {
        throw BasicOperatorFailure('invalid_batch', rowIndex: rowIndex);
      }
      for (var cell = 0; cell < row.length; cell++) {
        final value = row[cell];
        if ((value is TextValue && value.value.length > budget.maxBytes) ||
            (value is DecimalValue && value.value.length > budget.maxBytes)) {
          throw const BasicOperatorFailure('budget_exceeded');
        }
        bytes += valueBytes(value);
        if (bytes > budget.maxBytes) {
          throw const BasicOperatorFailure('budget_exceeded');
        }
      }
    }
    return budget;
  }

  static void checkActive(OperationContext context) => _checkActive(context);

  static void checkArgumentIds(Iterable<String> values) {
    for (final value in values) {
      if (value.isEmpty ||
          value.length > 256 ||
          utf8.encode(value).length > 1024) {
        throw const BasicOperatorFailure('invalid_argument');
      }
    }
  }

  static Map<ColumnId, int> columnIndexes(List<QueryColumn> columns) {
    final result = <ColumnId, int>{};
    for (var index = 0; index < columns.length; index++) {
      if (result.containsKey(columns[index].id)) {
        throw BasicOperatorFailure(
          'duplicate_column',
          columnId: columns[index].id,
        );
      }
      result[columns[index].id] = index;
    }
    return result;
  }

  static int valueBytes(TypedValue value) => switch (value) {
    NullValue() => 1,
    BooleanValue() => 1,
    IntegerValue(:final value) => value.toString().length,
    DecimalValue(:final value) => utf8.encode(value).length,
    TextValue(:final value) => utf8.encode(value).length,
    DateTimeValue(:final value) => utf8.encode(value.toIso8601String()).length,
    DateOnlyValue(:final value) => utf8.encode(value).length,
    TimeOnlyValue(:final value) => utf8.encode(value).length,
    BinaryValue(:final value) => value.length,
  };

  static String logicalType(QueryColumn column) => column.logicalType;

  static bool valueMatchesType(TypedValue value, String logicalType) {
    if (value is NullValue) return true;
    return switch (logicalType) {
      'text' || 'string' => value is TextValue,
      'boolean' || 'bool' => value is BooleanValue,
      'integer' ||
      'int' => value is IntegerValue && _isPortableInteger(value.value),
      'decimal' => value is DecimalValue && _validDecimal(value.value),
      'datetime' || 'timestamp' => value is DateTimeValue,
      'date' => value is DateOnlyValue,
      'time' => value is TimeOnlyValue,
      _ => false,
    };
  }

  static bool isNull(TypedValue value) => value is NullValue;

  static int compare(TypedValue left, TypedValue right) {
    if (_isNumeric(left) && _isNumeric(right)) {
      return _asDecimal(left).compareTo(_asDecimal(right));
    }
    if (left is TextValue && right is TextValue) {
      return _compareCodePoints(left.value, right.value);
    }
    if (left is DateTimeValue && right is DateTimeValue) {
      return left.value.toUtc().compareTo(right.value.toUtc());
    }
    if (left is DateOnlyValue && right is DateOnlyValue) {
      return left.compareTo(right);
    }
    if (left is TimeOnlyValue && right is TimeOnlyValue) {
      return left.compareTo(right);
    }
    throw const BasicOperatorFailure('type_mismatch');
  }

  static bool equals(TypedValue left, TypedValue right) {
    if (left is NullValue || right is NullValue) {
      return left is NullValue && right is NullValue;
    }
    if (_isNumeric(left) && _isNumeric(right)) {
      return compare(left, right) == 0;
    }
    if (left.runtimeType != right.runtimeType) return false;
    return switch ((left, right)) {
      (BooleanValue(value: final value), BooleanValue(value: final other)) =>
        value == other,
      (IntegerValue(value: final value), IntegerValue(value: final other)) =>
        value == other,
      (DecimalValue(value: final value), DecimalValue(value: final other)) =>
        _asDecimal(DecimalValue(value))
                .compareTo(_asDecimal(DecimalValue(other))) ==
            0,
      (TextValue(value: final value), TextValue(value: final other)) =>
        value == other,
      (DateTimeValue(value: final value), DateTimeValue(value: final other)) =>
        value.toUtc() == other.toUtc(),
      (DateOnlyValue(value: final value), DateOnlyValue(value: final other)) =>
        value == other,
      (TimeOnlyValue(), TimeOnlyValue()) =>
        (left as TimeOnlyValue).compareTo(right as TimeOnlyValue) == 0,
      (
        BinaryValue(value: final leftBytes),
        BinaryValue(value: final rightBytes),
      ) =>
        _bytesEqual(leftBytes, rightBytes),
      _ => false,
    };
  }

  static String identity(TypedValue value) => switch (value) {
    NullValue() => 'null:',
    BooleanValue(:final value) => 'bool:$value',
    IntegerValue(:final value) => 'number:${value.toString()}',
    DecimalValue(:final value) => 'number:${_asDecimal(DecimalValue(value))}',
    TextValue(:final value) => 'text:${jsonEncode(value)}',
    DateTimeValue(:final value) =>
      'datetime:${value.toUtc().toIso8601String()}',
    DateOnlyValue(:final value) => 'date:$value',
    TimeOnlyValue(:final value) => 'time:${value.nanosecondsSinceMidnight}',
    BinaryValue(:final value) => 'binary:${base64Encode(value)}',
  };

  static DecimalNumber decimal(TypedValue value) => _asDecimal(value);

  static DecimalNumber parseDecimal(String value) => DecimalNumber.parse(value);

  static int parsePortableInteger(String source) {
    late final BigInt parsed;
    try {
      parsed = BigInt.parse(source);
    } on FormatException {
      throw const BasicOperatorFailure('conversion_precision_overflow');
    }
    if (!_isPortableIntegerValue(parsed)) {
      throw const BasicOperatorFailure('conversion_precision_overflow');
    }
    final result = int.tryParse(source);
    if (result == null) {
      throw const BasicOperatorFailure('conversion_precision_overflow');
    }
    return result;
  }

  static String canonicalDecimal(String value) =>
      DecimalNumber.parse(value).toString();

  static void _checkActive(OperationContext context) {
    try {
      context.checkActive();
    } on OperationCancelled {
      throw const BasicOperatorFailure('cancelled');
    } on OperationDeadlineExceeded {
      throw const BasicOperatorFailure('deadline_exceeded');
    }
  }

  static bool _isNumeric(TypedValue value) =>
      value is IntegerValue || value is DecimalValue;

  static DecimalNumber _asDecimal(TypedValue value) => switch (value) {
    IntegerValue(:final value) => DecimalNumber(BigInt.from(value), 0),
    DecimalValue(:final value) => DecimalNumber.parse(value),
    _ => throw const BasicOperatorFailure('type_mismatch'),
  };

  static bool _bytesEqual(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  static bool _validDecimal(String value) {
    try {
      DecimalNumber.parse(value);
      return true;
    } on BasicOperatorFailure {
      return false;
    }
  }

  static bool _isPortableInteger(int value) =>
      _isPortableIntegerValue(BigInt.from(value));

  static bool _isPortableIntegerValue(BigInt value) =>
      value.abs() <= _maxPortableInteger;

  static int _compareCodePoints(String left, String right) {
    final leftIterator = left.runes.iterator;
    final rightIterator = right.runes.iterator;
    while (leftIterator.moveNext()) {
      if (!rightIterator.moveNext()) return 1;
      final comparison = leftIterator.current.compareTo(rightIterator.current);
      if (comparison != 0) return comparison;
    }
    return rightIterator.moveNext() ? -1 : 0;
  }
}
