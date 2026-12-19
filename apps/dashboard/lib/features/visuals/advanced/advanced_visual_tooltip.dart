import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

import 'advanced_visual_tooltip_text.dart';

final class AdvancedVisualTooltip extends StatelessWidget {
  const AdvancedVisualTooltip({required this.point});

  final Map<String, Object?> point;

  @override
  Widget build(BuildContext context) {
    final category = point['category'] is String
        ? formatAdvancedTooltipScalar(point['category'] as String)
        : 'Data point';
    final lines = <String>[];
    final boundValues = point['boundValues'];
    if (boundValues is Map) {
      final entries = boundValues.entries
          .where(
            (entry) => entry.key is String && entry.value is TypedValue,
          )
          .toList(growable: false);
      for (final entry in entries.take(16)) {
        if (entry.key is String && entry.value is TypedValue) {
          lines.add(
            formatAdvancedTooltipScalar(entry.key as String) +
                ': ' +
                formatAdvancedTooltipTypedValue(entry.value as TypedValue),
          );
        }
      }
      if (entries.length > 16) {
        lines.add('${entries.length - 16} more bound values');
      }
    }
    for (final key in const <String>{
      'displayValue',
      'xDisplayValue',
      'runningTotal',
      'latitude',
      'longitude',
    }) {
      final value = point[key];
      if (value != null) {
        final text = formatAdvancedTooltipScalar(value);
        if (text.isNotEmpty) lines.add(text);
      }
    }
    final message = lines.isEmpty
        ? category
        : category + ': ' + lines.join(', ');
    return Tooltip(
      message: message,
      child: Semantics(
        label: 'Data point, ' + message,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.circle, size: 10),
          title: Text(category, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: lines.isEmpty ? null : Text(lines.join(' · ')),
        ),
      ),
    );
  }

}
