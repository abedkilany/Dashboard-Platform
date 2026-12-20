import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_basic_visual_projector.dart';
import 'advanced_visual_projection_types.dart';
import 'decimal_amount.dart';

abstract final class DecompositionVisualProjector {
  static AdvancedProjectionResult project(
    QueryBatch batch,
    Map<String, int> roles,
    List<String> warnings,
  ) {
    final dimensions =
        roles.keys.where((key) => key.startsWith('dimension_')).toList()
          ..sort((a, b) => a.compareTo(b));
    if (dimensions.isEmpty) {
      return const AdvancedProjectionFailure(
        'missingBinding',
        'A decomposition dimension is required.',
      );
    }

    final sums = <String, DecimalAmount>{};
    final labels = <String, List<String>>{};
    final parents = <String, String?>{};
    final filterPaths = <String, List<Map<String, Object?>>>{};
    for (var rowIndex = 0; rowIndex < batch.rows.length; rowIndex++) {
      final row = batch.rows[rowIndex];
      final value = AdvancedBasicVisualProjector.decimal(
        row[roles['root_value']!],
      );
      if (value == null) {
        warnings.add('Missing root value at row ' + rowIndex.toString() + '.');
        continue;
      }
      var parentKey = '';
      var encodedPath = '';
      final pathLabels = <String>[];
      final pathFilters = <Map<String, Object?>>[];
      for (final role in dimensions) {
        final typed = row[roles[role]!];
        pathFilters.add(<String, Object?>{
          'role': role,
          'columnId': batch.columns[roles[role]!].id,
          'value': typed,
        });
        pathLabels.add(AdvancedBasicVisualProjector.display(typed));
        encodedPath += _frame(role, _stableTypedKey(typed));
        final key = encodedPath;
        sums[key] = (sums[key] ?? DecimalAmount.zero) + value;
        labels[key] = List<String>.unmodifiable(pathLabels);
        parents[key] = parentKey.isEmpty ? null : parentKey;
        filterPaths[key] = List<Map<String, Object?>>.unmodifiable(pathFilters);
        parentKey = key;
      }
    }

    final points = <Map<String, Object?>>[];
    for (final entry in sums.entries) {
      final plotted = AdvancedBasicVisualProjector.plot(entry.value);
      if (plotted == null) {
        return const AdvancedProjectionFailure(
          'limitExceeded',
          'Decomposition total is outside finite display range.',
        );
      }
      final path = labels[entry.key] ?? const <String>[];
      points.add(<String, Object?>{
        'category': path.isEmpty ? '' : path.last,
        'path': path,
        'nodeKey': entry.key,
        'parentKey': parents[entry.key],
        'depth': path.length,
        'filters': filterPaths[entry.key] ?? const <Map<String, Object?>>[],
        'value': plotted,
        'displayValue': entry.value.toString(),
        'sourceRow': null,
      });
    }
    points.sort((a, b) {
      final depthCompare = (a['depth']! as int).compareTo(b['depth']! as int);
      if (depthCompare != 0) return depthCompare;
      final left = a['path']! as List<String>;
      final right = b['path']! as List<String>;
      for (var i = 0; i < left.length && i < right.length; i++) {
        final compared = left[i].compareTo(right[i]);
        if (compared != 0) return compared;
      }
      return 0;
    });
    return AdvancedProjectionSuccess(points);
  }

  static String _frame(String role, String value) =>
      role + value.length.toString() + ':' + value;

  static String _stableTypedKey(TypedValue value) => switch (value) {
    NullValue() => 'null',
    BooleanValue(:final value) => 'bool:' + value.toString(),
    IntegerValue(:final value) => 'int:' + value.toString(),
    DecimalValue(:final value) => 'decimal:' + value,
    TextValue(:final value) => 'text:' + value.length.toString() + ':' + value,
    DateTimeValue(:final value) =>
      'datetime:' + value.toUtc().toIso8601String(),
    DateOnlyValue(:final value) => 'date:' + value,
    TimeOnlyValue(:final value) => 'time:' + value,
    BinaryValue() => 'binary-not-supported',
  };
}
