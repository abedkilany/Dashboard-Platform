import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Conservative byte estimate used to cap streaming preview handoffs.
abstract final class CatalogBatchSizer {
  static int estimateBytes(QueryBatch batch) {
    var total = 0;
    void add(int value) {
      if (value < 0 || total > 0x7fffffff - value) {
        total = 0x7fffffff;
      } else {
        total += value;
      }
    }

    int textBytes(String value) => value.length * 4;
    for (final column in batch.columns) {
      add(
        textBytes(column.id) +
            textBytes(column.name) +
            textBytes(column.logicalType),
      );
    }
    for (final row in batch.rows) {
      for (final value in row) {
        switch (value) {
          case NullValue():
            add(1);
          case BooleanValue():
            add(1);
          case IntegerValue(:final value):
            add(textBytes(value.toString()));
          case DecimalValue(:final value):
            add(textBytes(value));
          case TextValue(:final value):
            add(textBytes(value));
          case DateTimeValue(:final value):
            add(textBytes(value.toIso8601String()));
          case DateOnlyValue(:final value):
            add(textBytes(value));
          case TimeOnlyValue(:final value):
            add(textBytes(value));
          case BinaryValue(:final value):
            add(value.length);
        }
      }
    }
    return total;
  }
}
