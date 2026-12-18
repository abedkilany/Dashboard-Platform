import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_budget_support.dart';
import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';

abstract final class AppendAdvancedOperator {
  static EngineResult<QueryBatch> append(
    AppendSpec spec,
    OperationContext context,
  ) {
    if (spec.inputs.length < 2) {
      return AdvancedOperatorSupport.failure(
        'D04_ARGUMENT_INVALID',
        'Append requires at least two ordered inputs.',
      );
    }
    return AdvancedOperatorSupport.run(spec.inputs.first, context, () {
      final first = spec.inputs.first;
      var totalRows = 0;
      var totalBytes = AdvancedBudgetSupport.estimateColumnBytes(
        spec.inputs.first.columns,
      );
      final rows = <List<TypedValue>>[];
      final warnings = <String>[];
      for (final input in spec.inputs) {
        context.checkActive();
        AdvancedOperatorSupport.validateInput(input, context);
        if (!AdvancedOperatorSupport.sameSchema(first.columns, input.columns)) {
          AdvancedOperatorSupport.fail(
            'D04_SCHEMA_MISMATCH',
            'Append input schemas must match exactly.',
          );
        }
        totalRows += input.rows.length;
        if (totalRows > AdvancedBudgetSupport.effectiveMaxRows(context, null)) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Append output exceeds the configured row limit.',
          );
        }
        AdvancedOperatorSupport.checkCellBudget(
          totalRows,
          first.columns.length,
          context,
        );
        totalBytes += AdvancedBudgetSupport.estimateRowsBytes(input.rows);
        if (totalBytes > AdvancedBudgetSupport.effectiveMaxBytes(context)) {
          AdvancedOperatorSupport.fail(
            'D04_BUDGET_EXCEEDED',
            'Append output exceeds the configured byte limit.',
          );
        }
        rows.addAll(input.rows);
        warnings.addAll(input.warnings);
      }
      return AdvancedOperatorSupport.batch(
        first.columns,
        rows,
        warnings,
        partial: spec.inputs.any((input) => input.partial),
      );
    });
  }
}
