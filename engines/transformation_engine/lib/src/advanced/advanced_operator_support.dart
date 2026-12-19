import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_batch_validation_support.dart';
import 'advanced_budget_support.dart';
import 'advanced_operator_specs.dart';
import 'advanced_value_semantics.dart';

abstract final class AdvancedOperatorSupport {
  static EngineResult<QueryBatch> run(
    QueryBatch input,
    OperationContext context,
    QueryBatch Function() operation,
  ) {
    try {
      validateInput(input, context);
      context.checkActive();
      final output = operation();
      validateOutput(output, context);
      return EngineResult<QueryBatch>.success(output);
    } on OperatorProblem catch (problem) {
      return failure(problem.code, problem.message);
    } on AdvancedValueProblem catch (problem) {
      return failure(problem.code, problem.message);
    } on AdvancedBudgetProblem catch (problem) {
      return failure(problem.code, problem.message);
    } on OperationCancelled {
      return failure('D04_CANCELLED', 'Transformation was cancelled.');
    } on OperationDeadlineExceeded {
      return failure(
        'D04_DEADLINE_EXCEEDED',
        'Transformation deadline elapsed.',
      );
    }
  }

  static void validateInput(QueryBatch input, OperationContext context) =>
      AdvancedBatchValidationSupport.validateInput(input, context);

  static void validateOutput(QueryBatch output, OperationContext context) =>
      AdvancedBatchValidationSupport.validateOutput(output, context);

  static void validateOutputColumns(
    List<QueryColumn> inputColumns,
    List<OutputColumnSpec> outputs,
    Set<int> removedIndexes,
  ) {
    final retained = <QueryColumn>[
      for (var index = 0; index < inputColumns.length; index++)
        if (!removedIndexes.contains(index)) inputColumns[index],
    ];
    final ids = retained.map((column) => column.id).toSet();
    final names = retained.map((column) => column.name).toSet();
    for (final output in outputs) {
      if (output.id.isEmpty ||
          output.name.isEmpty ||
          output.logicalType.isEmpty ||
          !ids.add(output.id) ||
          !names.add(output.name)) {
        fail(
          'D04_DUPLICATE_OUTPUT',
          'Output column ID or name is invalid or duplicated.',
        );
      }
    }
  }

  static int columnIndex(QueryBatch input, String id) {
    final index = input.columns.indexWhere((column) => column.id == id);
    if (index < 0)
      fail('D04_COLUMN_MISSING', 'A referenced input column is missing.');
    return index;
  }

  static bool valueMatchesLogicalType(TypedValue value, String logicalType) =>
      switch (value) {
        NullValue() => true,
        BooleanValue() => logicalType == 'boolean',
        IntegerValue() => logicalType == 'integer',
        DecimalValue() => logicalType == 'decimal',
        TextValue() => logicalType == 'text',
        DateTimeValue() => logicalType == 'datetime',
        DateOnlyValue() => logicalType == 'date',
        TimeOnlyValue() => logicalType == 'time',
        BinaryValue() => logicalType == 'binary',
      };

  static bool sameValue(
    TypedValue left,
    TypedValue right,
    TextComparison comparison,
  ) {
    if (left is TextValue && right is TextValue) {
      return comparison == TextComparison.ordinal
          ? left.value == right.value
          : left.value.toLowerCase() == right.value.toLowerCase();
    }
    if ((left is IntegerValue || left is DecimalValue) &&
        (right is IntegerValue || right is DecimalValue)) {
      return AdvancedValueSemantics.compareValues(left, right) == 0;
    }
    if (left is NullValue || right is NullValue)
      return left is NullValue && right is NullValue;
    if (left.runtimeType != right.runtimeType) return false;
    return AdvancedValueSemantics.valueIdentity(left) ==
        AdvancedValueSemantics.valueIdentity(right);
  }

  static bool joinTypesCompatible(String left, String right) =>
      left == right ||
      (left == 'integer' && right == 'decimal') ||
      (left == 'decimal' && right == 'integer');

  static String? joinKey(
    List<TypedValue> row,
    List<int> indexes,
    bool nullsEqual,
  ) {
    final values = <TypedValue>[for (final index in indexes) row[index]];
    if (!nullsEqual && values.any((value) => value is NullValue)) return null;
    return jsonEncode(
      values.map((value) {
        if (value is IntegerValue || value is DecimalValue) {
          return <Object?>[
            'number',
            AdvancedValueSemantics.canonicalDecimal(
              AdvancedValueSemantics.decimalValue(value),
            ),
          ];
        }
        return AdvancedValueSemantics.valueIdentity(value);
      }).toList(),
    );
  }

  static List<QueryColumn> disambiguateRightColumns(
    List<QueryColumn> left,
    List<QueryColumn> right,
    String prefix, {
    required bool nullable,
  }) {
    final names = left.map((column) => column.name).toSet();
    final ids = left.map((column) => column.id).toSet();
    final result = <QueryColumn>[];
    for (final column in right) {
      var name = '$prefix${column.name}';
      var suffix = 2;
      while (!names.add(name)) {
        name = '$prefix${column.name} ($suffix)';
        suffix++;
      }
      var id = 'join:right:${column.id}';
      suffix = 2;
      while (!ids.add(id)) {
        id = 'join:right:${column.id}:$suffix';
        suffix++;
      }
      result.add(
        QueryColumn(
          id: id,
          name: name,
          logicalType: column.logicalType,
          nullable: nullable || column.nullable,
        ),
      );
    }
    return result;
  }

  static bool sameSchema(List<QueryColumn> left, List<QueryColumn> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      final a = left[index];
      final b = right[index];
      if (a.id != b.id ||
          a.name != b.name ||
          a.logicalType != b.logicalType ||
          a.nullable != b.nullable) {
        return false;
      }
    }
    return true;
  }

  static void checkCellBudget(int rows, int columns, OperationContext context) {
    final maxCells = AdvancedBudgetSupport.effectiveMaxBytes(context);
    if (rows < 0 ||
        columns < 0 ||
        (columns > 0 && rows > maxCells ~/ columns)) {
      fail(
        'D04_BUDGET_EXCEEDED',
        'Estimated output cell count exceeds the configured byte budget.',
      );
    }
  }

  static QueryBatch batch(
    List<QueryColumn> columns,
    List<List<TypedValue>> rows,
    List<String> warnings, {
    bool partial = false,
  }) => QueryBatch(
    columns: columns,
    rows: rows,
    partial: partial,
    warnings: warnings,
  );

  static EngineResult<QueryBatch> failure(String code, String message) =>
      EngineResult<QueryBatch>.failure(
        EngineFailure(code: code, message: message),
      );

  static Never fail(String code, String message) =>
      throw OperatorProblem(code, message);
}

final class OperatorProblem implements Exception {
  const OperatorProblem(this.code, this.message);
  final String code;
  final String message;
}
