import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

final class AdvancedVisualTooltip extends StatelessWidget {
  const AdvancedVisualTooltip({required this.point});

  final Map<String, Object?> point;

  @override
  Widget build(BuildContext context) {
    final category = point['category'] is String
        ? point['category'] as String
        : 'Data point';
    final lines = <String>[];
    final boundValues = point['boundValues'];
    if (boundValues is Map) {
      for (final entry in boundValues.entries) {
        if (entry.key is String && entry.value is TypedValue) {
          lines.add(
            (entry.key as String) +
                ': ' +
                _typedText(entry.value as TypedValue),
          );
        }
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
      if (value != null) lines.add(_safeText(value));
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

  static String _typedText(TypedValue value) => switch (value) {
    NullValue() => '(blank)',
    BooleanValue(:final value) => value.toString(),
    IntegerValue(:final value) => value.toString(),
    DecimalValue(:final value) => value,
    TextValue(:final value) => value,
    DateTimeValue(:final value) => value.toIso8601String(),
    BinaryValue() => '[binary]',
  };

  static String _safeText(Object value) {
    if (value is String)
      return value.length > 120 ? value.substring(0, 120) : value;
    if (value is num && value.isFinite) return value.toString();
    return '';
  }
}
