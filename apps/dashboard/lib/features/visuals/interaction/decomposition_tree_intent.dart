import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Builds the frozen W02 visual-selection contract from typed bound values.
/// This is an intent only; D09 must revalidate current context before applying.
abstract final class VisualSelectionIntent {
  /// Defensively validates a selection returned by the registry before the
  /// application delegates it to the independently reauthorizing D09 filter
  /// boundary.
  static bool isValidResolvedIntent(
    FilterIntent intent, {
    required String visualId,
  }) {
    final fields = intent.fields;
    final filters = fields['filters'];
    final nodeKey = fields['nodeKey'];
    if (visualId.isEmpty ||
        intent.schemaVersion != 1 ||
        fields.keys.toSet().difference(const <String>{
          'intent',
          'visualId',
          'nodeKey',
          'filters',
        }).isNotEmpty ||
        fields.length != 4 ||
        fields['intent'] != 'visualSelection' ||
        fields['visualId'] != visualId ||
        nodeKey is! String ||
        nodeKey.isEmpty ||
        nodeKey.length > 512 ||
        nodeKey.contains('\u0000') ||
        filters is! List ||
        filters.isEmpty ||
        filters.length > 64) {
      return false;
    }
    final columns = <String>{};
    for (final filter in filters) {
      if (filter is! Map ||
          filter.keys.toSet().difference(const <String>{
            'columnId',
            'operator',
            'value',
          }).isNotEmpty ||
          filter.length != 3 ||
          filter['columnId'] is! String ||
          (filter['columnId'] as String).isEmpty ||
          filter['operator'] != 'equals' ||
          filter['value'] is! TypedValue ||
          filter['value'] is NullValue ||
          !_filterValueAllowed(filter['value'] as TypedValue) ||
          !columns.add(filter['columnId'] as String)) {
        return false;
      }
    }
    return true;
  }

  static FilterIntent? fromBoundValues({
    required VisualSpec spec,
    required String nodeKey,
    required Map<String, TypedValue> boundValues,
  }) {
    if (spec.id.isEmpty ||
        nodeKey.isEmpty ||
        nodeKey.length > 512 ||
        nodeKey.contains('\u0000') ||
        boundValues.isEmpty ||
        boundValues.length > 64 ||
        spec.bindings.length > 256) {
      return null;
    }
    final filters = <Map<String, Object?>>[];
    final columns = <String>{};
    final bindingsByRole = <String, VisualBinding>{
      for (final binding in spec.bindings) binding.role: binding,
    };
    if (bindingsByRole.length != spec.bindings.length) return null;
    for (final entry in boundValues.entries) {
      final binding = bindingsByRole[entry.key];
      if (binding == null ||
          binding.columnId.isEmpty ||
          !_filterValueAllowed(entry.value) ||
          !columns.add(binding.columnId)) {
        return null;
      }
      filters.add(<String, Object?>{
        'columnId': binding.columnId,
        'operator': 'equals',
        'value': entry.value,
      });
    }
    if (filters.isEmpty) return null;
    return FilterIntent(
      schemaVersion: 1,
      fields: <String, Object?>{
        'intent': 'visualSelection',
        'visualId': spec.id,
        'nodeKey': nodeKey,
        'filters': List<Map<String, Object?>>.unmodifiable(filters),
      },
    );
  }

  static bool _filterValueAllowed(TypedValue value) => switch (value) {
    TextValue(:final value) =>
      value.length <= 4096 && !value.contains('\u0000'),
    DecimalValue(:final value) => value.length <= 256,
    BinaryValue() => false,
    _ => true,
  };
}

/// Converts one bound decomposition node into a versioned draft intent.
abstract final class DecompositionTreeIntent {
  static FilterIntent? fromNode({
    required VisualSpec spec,
    required Map<String, Object?> node,
  }) {
    final nodeKey = node['nodeKey'];
    final rawFilters = node['filters'];
    if (nodeKey is! String ||
        nodeKey.isEmpty ||
        rawFilters is! List ||
        rawFilters.isEmpty) {
      return null;
    }
    final bindingsByRole = <String, VisualBinding>{
      for (final binding in spec.bindings) binding.role: binding,
    };
    final boundValues = <String, TypedValue>{};
    for (final raw in rawFilters) {
      if (raw is! Map ||
          raw['role'] is! String ||
          raw['columnId'] is! String ||
          raw['value'] is! TypedValue) {
        return null;
      }
      final role = raw['role'] as String;
      final binding = bindingsByRole[role];
      if (binding == null ||
          binding.columnId != raw['columnId'] ||
          boundValues.containsKey(role)) {
        return null;
      }
      boundValues[role] = raw['value'] as TypedValue;
    }
    return VisualSelectionIntent.fromBoundValues(
      spec: spec,
      nodeKey: nodeKey,
      boundValues: boundValues,
    );
  }
}
