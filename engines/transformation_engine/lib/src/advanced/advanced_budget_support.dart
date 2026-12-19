import 'package:dashboard_contracts/dashboard_contracts.dart';

abstract final class AdvancedBudgetSupport {
  static const int _defaultMaxRows = 100000;
  static const int _defaultMaxBytes = 64 * 1024 * 1024;

  static int estimateBytes(QueryBatch batch) {
    var bytes = estimateColumnBytes(batch.columns);
    for (final row in batch.rows) {
      for (final value in row) {
        bytes = _boundedAdd(bytes, estimateValueBytes(value));
      }
      bytes = _boundedAdd(bytes, 24 + row.length * 8);
    }
    return bytes;
  }

  /// Conservative byte estimate that does not allocate an encoded copy.
  static int estimateColumnBytes(List<QueryColumn> columns) {
    var bytes = 0;
    for (final column in columns) {
      bytes = _boundedAdd(bytes, _textBytes(column.id));
      bytes = _boundedAdd(bytes, _textBytes(column.name));
      bytes = _boundedAdd(bytes, _textBytes(column.logicalType));
      bytes = _boundedAdd(bytes, 16);
    }
    return bytes;
  }

  static int estimateRowsBytes(Iterable<List<TypedValue>> rows) {
    var bytes = 0;
    for (final row in rows) {
      bytes = _boundedAdd(bytes, estimateRowBytes(row));
      // Account conservatively for a row object and its reference storage.
      bytes = _boundedAdd(bytes, 24 + row.length * 8);
    }
    return bytes;
  }

  static int estimateRowBytes(Iterable<TypedValue> row) {
    var bytes = 0;
    for (final value in row) {
      bytes = _boundedAdd(bytes, estimateValueBytes(value));
    }
    return bytes;
  }

  static int estimateValueBytes(TypedValue value) => switch (value) {
    NullValue() => 1,
    BooleanValue() => 5,
    IntegerValue(:final value) => value.toString().length * 3 + 8,
    DecimalValue(:final value) => _textBytes(value),
    TextValue(:final value) => _textBytes(value),
    DateTimeValue() => 64,
    DateOnlyValue(:final value) => value.length + 8,
    TimeOnlyValue(:final value) => value.length + 8,
    BinaryValue(:final value) => value.length,
  };

  /// Checks all output limits before a row is added to an allocated result.
  static int checkBeforeAppend({
    required int currentRows,
    required int currentBytes,
    required Iterable<TypedValue> row,
    required List<QueryColumn> columns,
    required OperationContext context,
    int? operatorRowLimit,
    String rowLimitFailureCode = 'D04_BUDGET_EXCEEDED',
  }) {
    return checkBeforeAppendBytes(
      currentRows: currentRows,
      currentBytes: currentBytes,
      rowBytes: estimateRowBytes(row),
      columnCount: columns.length,
      context: context,
      operatorRowLimit: operatorRowLimit,
      rowLimitFailureCode: rowLimitFailureCode,
    );
  }

  static int checkBeforeAppendBytes({
    required int currentRows,
    required int currentBytes,
    required int rowBytes,
    required int columnCount,
    required OperationContext context,
    int? operatorRowLimit,
    String rowLimitFailureCode = 'D04_BUDGET_EXCEEDED',
  }) {
    final maxRows = effectiveMaxRows(context, operatorRowLimit);
    if (currentRows >= maxRows) {
      throw AdvancedBudgetProblem(
        'Output exceeds the configured row limit.',
        code: rowLimitFailureCode,
      );
    }
    final nextRows = currentRows + 1;
    final maxBytes = effectiveMaxBytes(context);
    if (columnCount > 0 && nextRows > maxBytes ~/ columnCount) {
      throw const AdvancedBudgetProblem(
        'Output exceeds the configured cell limit.',
      );
    }
    var nextBytes = _boundedAdd(currentBytes, rowBytes);
    nextBytes = _boundedAdd(nextBytes, 24 + columnCount * 8);
    if (nextBytes > maxBytes) {
      throw const AdvancedBudgetProblem(
        'Output exceeds the configured byte limit.',
      );
    }
    return nextBytes;
  }

  static int _textBytes(String text) => _boundedAdd(8, text.length * 3);

  static int _boundedAdd(int left, int right) {
    if (right > 0x7fffffffffffffff - left) return 0x7fffffffffffffff;
    return left + right;
  }

  static int effectiveMaxRows(OperationContext context, int? operatorLimit) {
    var result = context.budget?.maxRows ?? _defaultMaxRows;
    if (operatorLimit != null && operatorLimit < result) result = operatorLimit;
    return result;
  }

  static int effectiveMaxBytes(OperationContext context) =>
      context.budget?.maxBytes ?? _defaultMaxBytes;
}

final class AdvancedBudgetProblem implements Exception {
  const AdvancedBudgetProblem(
    this.message, {
    this.code = 'D04_BUDGET_EXCEEDED',
  });
  final String message;
  final String code;
}
