import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_types.dart';
import 'basic_validation.dart';

/// Typed filtering and deterministic multi-key sorting over bounded batches.
abstract final class BasicFilterSort {
  /// Filters with an immutable V2 predicate tree. `and`/`or` children are
  /// evaluated in order and null comparisons are explicit leaf operators.
  static QueryBatch filterRowsByPredicate({
    required QueryBatch input,
    required BasicPredicate predicate,
    required OperationContext context,
  }) {
    BasicValidation.checkInput(input, context);
    final indexes = BasicValidation.columnIndexes(input.columns);
    _validatePredicate(predicate, input.columns, indexes);
    final rows = <List<TypedValue>>[];
    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      if (_matchesPredicate(
        predicate,
        input.rows[rowIndex],
        input.columns,
        indexes,
        rowIndex,
      )) {
        rows.add(input.rows[rowIndex]);
      }
    }
    return QueryBatch(
      columns: input.columns,
      rows: rows,
      continuation: input.continuation,
      partial: input.partial,
      warnings: input.warnings,
    );
  }

  static QueryBatch filterRows({
    required QueryBatch input,
    required BasicFilter filter,
    required OperationContext context,
  }) {
    BasicValidation.checkInput(input, context);
    BasicValidation.checkArgumentIds(<String>[
      filter.columnId,
      filter.operatorId,
    ]);
    final argument = filter.value;
    if ((argument is TextValue &&
            argument.value.length > context.budget!.maxBytes) ||
        (argument is DecimalValue &&
            argument.value.length > context.budget!.maxBytes) ||
        (argument != null &&
            BasicValidation.valueBytes(argument) > context.budget!.maxBytes)) {
      throw const BasicOperatorFailure('budget_exceeded');
    }
    final indexes = BasicValidation.columnIndexes(input.columns);
    final columnIndex = indexes[filter.columnId];
    if (columnIndex == null) {
      throw BasicOperatorFailure('unknown_column', columnId: filter.columnId);
    }
    _validateFilter(filter, input.columns[columnIndex]);

    final rows = <List<TypedValue>>[];
    for (var index = 0; index < input.rows.length; index++) {
      if (index % 64 == 0) BasicValidation.checkActive(context);
      final value = input.rows[index][columnIndex];
      if (filter.operatorId != 'is_null' &&
          filter.operatorId != 'is_not_null' &&
          value is! NullValue &&
          !BasicValidation.valueMatchesType(
            value,
            BasicValidation.logicalType(input.columns[columnIndex]),
          )) {
        throw BasicOperatorFailure(
          'type_mismatch',
          rowIndex: index,
          columnId: filter.columnId,
        );
      }
      if (_matches(value, filter)) rows.add(input.rows[index]);
    }
    return QueryBatch(
      columns: input.columns,
      rows: rows,
      continuation: input.continuation,
      partial: input.partial,
      warnings: input.warnings,
    );
  }

  static QueryBatch sortRows({
    required QueryBatch input,
    required List<BasicSortKey> keys,
    required OperationContext context,
  }) {
    BasicValidation.checkInput(input, context);
    if (keys.isEmpty || keys.length > BasicValidation.maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    BasicValidation.checkArgumentIds(keys.map((key) => key.columnId));
    final indexes = BasicValidation.columnIndexes(input.columns);
    final positions = <int>[];
    final seen = <ColumnId>{};
    for (final key in keys) {
      if (!seen.add(key.columnId)) {
        throw BasicOperatorFailure('duplicate_column', columnId: key.columnId);
      }
      final index = indexes[key.columnId];
      if (index == null) {
        throw BasicOperatorFailure('unknown_column', columnId: key.columnId);
      }
      final type = BasicValidation.logicalType(input.columns[index]);
      if (type == 'boolean' || type == 'bool') {
        throw BasicOperatorFailure(
          'unsupported_comparison',
          columnId: key.columnId,
        );
      }
      positions.add(index);
    }
    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      for (var keyIndex = 0; keyIndex < positions.length; keyIndex++) {
        final value = input.rows[rowIndex][positions[keyIndex]];
        if (value is! NullValue &&
            !BasicValidation.valueMatchesType(
              value,
              BasicValidation.logicalType(input.columns[positions[keyIndex]]),
            )) {
          throw BasicOperatorFailure(
            'type_mismatch',
            rowIndex: rowIndex,
            columnId: keys[keyIndex].columnId,
          );
        }
      }
    }

    final order = List<int>.generate(input.rows.length, (index) => index);
    var comparisons = 0;
    order.sort((leftIndex, rightIndex) {
      comparisons++;
      if (comparisons % 64 == 0) BasicValidation.checkActive(context);
      final left = input.rows[leftIndex];
      final right = input.rows[rightIndex];
      for (var keyIndex = 0; keyIndex < keys.length; keyIndex++) {
        final key = keys[keyIndex];
        final leftValue = left[positions[keyIndex]];
        final rightValue = right[positions[keyIndex]];
        final comparison = _compareWithNullOrder(leftValue, rightValue, key);
        if (comparison != 0) return comparison;
      }
      return leftIndex.compareTo(rightIndex);
    });
    BasicValidation.checkActive(context);
    return QueryBatch(
      columns: input.columns,
      rows: <List<TypedValue>>[
        for (final rowIndex in order) input.rows[rowIndex],
      ],
      continuation: input.continuation,
      partial: input.partial,
      warnings: input.warnings,
    );
  }

  static void _validateFilter(BasicFilter filter, QueryColumn column) {
    const nullOperators = <String>{'is_null', 'is_not_null'};
    const equalityOperators = <String>{'eq', 'neq'};
    const orderedOperators = <String>{'lt', 'lte', 'gt', 'gte'};
    const textOperators = <String>{'contains', 'starts_with', 'ends_with'};
    final op = filter.operatorId;
    if (!nullOperators.contains(op) &&
        !equalityOperators.contains(op) &&
        !orderedOperators.contains(op) &&
        !textOperators.contains(op)) {
      throw const BasicOperatorFailure('unsupported_comparison');
    }
    if (nullOperators.contains(op)) {
      if (filter.value != null) {
        throw const BasicOperatorFailure('invalid_argument');
      }
      return;
    }
    final argument = filter.value;
    if (argument == null || argument is NullValue) {
      throw const BasicOperatorFailure('missing_argument');
    }
    if (!BasicValidation.valueMatchesType(
      argument,
      BasicValidation.logicalType(column),
    )) {
      throw BasicOperatorFailure('type_mismatch', columnId: column.id);
    }
    if (orderedOperators.contains(op) &&
        (argument is BooleanValue || argument is BinaryValue)) {
      throw BasicOperatorFailure('unsupported_comparison', columnId: column.id);
    }
    if (textOperators.contains(op) && argument is! TextValue) {
      throw BasicOperatorFailure('type_mismatch', columnId: column.id);
    }
  }

  static void _validatePredicate(
    BasicPredicate predicate,
    List<QueryColumn> columns,
    Map<ColumnId, int> indexes,
  ) {
    switch (predicate) {
      case BasicPredicateLeaf(:final columnId, :final operatorId, :final value):
        BasicValidation.checkArgumentIds(<String>[columnId, operatorId]);
        final index = indexes[columnId];
        if (index == null) {
          throw BasicOperatorFailure('unknown_column', columnId: columnId);
        }
        final filter = BasicFilter(
          columnId: columnId,
          operatorId: _toLegacyOperator(operatorId),
          value: value,
        );
        _validateFilter(filter, columns[index]);
      case BasicPredicateAnd(:final arguments):
        if (arguments.isEmpty || arguments.length > 128) {
          throw const BasicOperatorFailure('invalid_argument');
        }
        for (final argument in arguments) {
          _validatePredicate(argument, columns, indexes);
        }
      case BasicPredicateOr(:final arguments):
        if (arguments.isEmpty || arguments.length > 128) {
          throw const BasicOperatorFailure('invalid_argument');
        }
        for (final argument in arguments) {
          _validatePredicate(argument, columns, indexes);
        }
      case BasicPredicateNot(:final argument):
        _validatePredicate(argument, columns, indexes);
    }
  }

  static bool _matchesPredicate(
    BasicPredicate predicate,
    List<TypedValue> row,
    List<QueryColumn> columns,
    Map<ColumnId, int> indexes,
    int rowIndex,
  ) {
    switch (predicate) {
      case BasicPredicateLeaf(:final columnId, :final operatorId, :final value):
        final actual = row[indexes[columnId]!];
        if (actual is! NullValue &&
            !BasicValidation.valueMatchesType(
              actual,
              BasicValidation.logicalType(columns[indexes[columnId]!]),
            )) {
          throw BasicOperatorFailure(
            'type_mismatch',
            rowIndex: rowIndex,
            columnId: columnId,
          );
        }
        return _matches(
          actual,
          BasicFilter(
            columnId: columnId,
            operatorId: _toLegacyOperator(operatorId),
            value: value,
          ),
        );
      case BasicPredicateAnd(:final arguments):
        for (final argument in arguments) {
          if (!_matchesPredicate(argument, row, columns, indexes, rowIndex)) {
            return false;
          }
        }
        return true;
      case BasicPredicateOr(:final arguments):
        for (final argument in arguments) {
          if (_matchesPredicate(argument, row, columns, indexes, rowIndex)) {
            return true;
          }
        }
        return false;
      case BasicPredicateNot(:final argument):
        return !_matchesPredicate(argument, row, columns, indexes, rowIndex);
    }
  }

  static String _toLegacyOperator(String operatorId) => switch (operatorId) {
    'isNull' => 'is_null',
    'isNotNull' => 'is_not_null',
    'ne' => 'neq',
    'startsWith' => 'starts_with',
    'endsWith' => 'ends_with',
    _ => operatorId,
  };

  static bool _matches(TypedValue actual, BasicFilter filter) {
    switch (filter.operatorId) {
      case 'is_null':
        return actual is NullValue;
      case 'is_not_null':
        return actual is! NullValue;
    }
    if (actual is NullValue) return false;
    final expected = filter.value!;
    switch (filter.operatorId) {
      case 'eq':
        return BasicValidation.equals(actual, expected);
      case 'neq':
        return !BasicValidation.equals(actual, expected);
      case 'lt':
        return BasicValidation.compare(actual, expected) < 0;
      case 'lte':
        return BasicValidation.compare(actual, expected) <= 0;
      case 'gt':
        return BasicValidation.compare(actual, expected) > 0;
      case 'gte':
        return BasicValidation.compare(actual, expected) >= 0;
      case 'contains':
        return (actual as TextValue).value.contains(
          (expected as TextValue).value,
        );
      case 'starts_with':
        return (actual as TextValue).value.startsWith(
          (expected as TextValue).value,
        );
      case 'ends_with':
        return (actual as TextValue).value.endsWith(
          (expected as TextValue).value,
        );
      default:
        throw const BasicOperatorFailure('unsupported_comparison');
    }
  }

  static int _compareWithNullOrder(
    TypedValue left,
    TypedValue right,
    BasicSortKey key,
  ) {
    if (left is NullValue && right is NullValue) return 0;
    if (left is NullValue) return key.nullsFirst ? -1 : 1;
    if (right is NullValue) return key.nullsFirst ? 1 : -1;
    final comparison = BasicValidation.compare(left, right);
    return key.ascending ? comparison : -comparison;
  }
}
