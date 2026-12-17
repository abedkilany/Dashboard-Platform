import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

abstract final class AdvancedBudgetSupport {
  static const int _defaultMaxRows = 100000;
  static const int _defaultMaxBytes = 64 * 1024 * 1024;

  static int estimateBytes(QueryBatch batch) {
    var bytes = 0;
    for (final column in batch.columns) {
      bytes +=
          utf8.encode(column.id).length +
          utf8.encode(column.name).length +
          utf8.encode(column.logicalType).length;
    }
    for (final row in batch.rows) {
      for (final value in row) {
        bytes += switch (value) {
          NullValue() => 1,
          BooleanValue() => 1,
          IntegerValue(:final value) => value.toString().length,
          DecimalValue(:final value) => utf8.encode(value).length,
          TextValue(:final value) => utf8.encode(value).length,
          DateTimeValue(:final value) => value.toUtc().toIso8601String().length,
          BinaryValue(:final value) => value.length,
        };
      }
    }
    return bytes;
  }

  static int effectiveMaxRows(OperationContext context, int? operatorLimit) {
    var result = context.budget?.maxRows ?? _defaultMaxRows;
    if (operatorLimit != null && operatorLimit < result) result = operatorLimit;
    return result;
  }

  static int effectiveMaxBytes(OperationContext context) =>
      context.budget?.maxBytes ?? _defaultMaxBytes;
}
