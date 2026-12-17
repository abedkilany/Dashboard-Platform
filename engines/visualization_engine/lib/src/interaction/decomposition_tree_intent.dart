import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Builds the W3 draft selection intent from one validated node's bound values.
/// D09 remains the consumer that applies the intent to page/report filter context.
abstract final class DecompositionTreeIntent {
  static FilterIntent? fromNode({
    required String visualId,
    required Map<String, Object?> node,
  }) {
    final nodeKey = node['nodeKey'];
    final rawFilters = node['filters'];
    if (visualId.isEmpty ||
        nodeKey is! String ||
        nodeKey.isEmpty ||
        rawFilters is! List ||
        rawFilters.isEmpty) {
      return null;
    }
    final filters = <Map<String, Object?>>[];
    final columns = <String>{};
    for (final raw in rawFilters) {
      if (raw is! Map ||
          raw['role'] is! String ||
          raw['columnId'] is! String ||
          (raw['columnId'] as String).isEmpty ||
          raw['value'] is! TypedValue) {
        return null;
      }
      final columnId = raw['columnId'] as String;
      if (!columns.add(columnId)) return null;
      filters.add(<String, Object?>{
        'columnId': columnId,
        'operator': 'equals',
        'value': raw['value'],
      });
    }
    return FilterIntent(
      schemaVersion: 1,
      fields: <String, Object?>{
        'intent': 'visualSelection',
        'visualId': visualId,
        'nodeKey': nodeKey,
        'filters': List<Map<String, Object?>>.unmodifiable(filters),
      },
    );
  }
}
