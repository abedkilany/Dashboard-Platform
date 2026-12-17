import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Returns only values whose columns are directly bound to the selected visual.
///
/// This projection does not authorize a result. Callers still require the D03
/// current-generation and authorization gate before showing a tooltip.
abstract final class TooltipAccessPolicy {
  static Map<String, TypedValue> projectBoundValues({
    required VisualSpec spec,
    required QueryBatch batch,
    required int rowIndex,
  }) {
    if (rowIndex < 0 || rowIndex >= batch.rows.length) {
      return const <String, TypedValue>{};
    }
    final indexes = <String, int>{};
    for (var i = 0; i < batch.columns.length; i++) {
      final id = batch.columns[i].id;
      if (indexes.containsKey(id)) return const <String, TypedValue>{};
      indexes[id] = i;
    }
    final row = batch.rows[rowIndex];
    if (row.length != batch.columns.length) return const <String, TypedValue>{};
    final result = <String, TypedValue>{};
    for (final binding in spec.bindings) {
      final index = indexes[binding.columnId];
      if (index == null || result.containsKey(binding.role)) {
        return const <String, TypedValue>{};
      }
      result[binding.role] = row[index];
    }
    return Map<String, TypedValue>.unmodifiable(result);
  }
}
