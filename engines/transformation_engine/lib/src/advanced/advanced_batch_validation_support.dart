import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_budget_support.dart';
import 'advanced_operator_support.dart';
import 'advanced_value_semantics.dart';

abstract final class AdvancedBatchValidationSupport {
  static void validateInput(QueryBatch input, OperationContext context) {
    if (input.columns.map((column) => column.id).toSet().length !=
        input.columns.length) {
      AdvancedOperatorSupport.fail(
        'D04_ARGUMENT_INVALID',
        'Input has duplicate column IDs.',
      );
    }
    for (final row in input.rows) {
      context.checkActive();
      if (row.length != input.columns.length) {
        AdvancedOperatorSupport.fail(
          'D04_ARGUMENT_INVALID',
          'Input row width does not match its schema.',
        );
      }
      for (var index = 0; index < row.length; index++) {
        if (row[index] is NullValue && !input.columns[index].nullable) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'Input null violates its non-nullable column.',
          );
        }
        if (!AdvancedOperatorSupport.valueMatchesLogicalType(
          row[index],
          input.columns[index].logicalType,
        )) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'Input value does not match its declared type.',
          );
        }
        if (row[index] is DecimalValue) {
          AdvancedValueSemantics.decimalValue(row[index]);
        }
      }
    }
    if (input.rows.length >
        AdvancedBudgetSupport.effectiveMaxRows(context, null)) {
      AdvancedOperatorSupport.fail(
        'D04_BUDGET_EXCEEDED',
        'Input exceeds the configured row limit.',
      );
    }
    if (AdvancedBudgetSupport.estimateBytes(input) >
        AdvancedBudgetSupport.effectiveMaxBytes(context)) {
      AdvancedOperatorSupport.fail(
        'D04_BUDGET_EXCEEDED',
        'Input exceeds the configured byte limit.',
      );
    }
  }

  static void validateOutput(QueryBatch output, OperationContext context) {
    if (output.rows.length >
            AdvancedBudgetSupport.effectiveMaxRows(context, null) ||
        AdvancedBudgetSupport.estimateBytes(output) >
            AdvancedBudgetSupport.effectiveMaxBytes(context)) {
      AdvancedOperatorSupport.fail(
        'D04_BUDGET_EXCEEDED',
        'Output exceeds the configured budget.',
      );
    }
    if (output.columns.map((column) => column.id).toSet().length !=
            output.columns.length ||
        output.columns.map((column) => column.name).toSet().length !=
            output.columns.length) {
      AdvancedOperatorSupport.fail(
        'D04_DUPLICATE_OUTPUT',
        'Output contains duplicate IDs or names.',
      );
    }
    for (final row in output.rows) {
      if (row.length != output.columns.length) {
        AdvancedOperatorSupport.fail(
          'D04_ARGUMENT_INVALID',
          'Output row width does not match its schema.',
        );
      }
      for (var index = 0; index < row.length; index++) {
        if (row[index] is NullValue && !output.columns[index].nullable) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'Output null violates its non-nullable column.',
          );
        }
        if (!AdvancedOperatorSupport.valueMatchesLogicalType(
          row[index],
          output.columns[index].logicalType,
        )) {
          AdvancedOperatorSupport.fail(
            'D04_TYPE_MISMATCH',
            'Output value does not match its declared type.',
          );
        }
      }
    }
  }
}
