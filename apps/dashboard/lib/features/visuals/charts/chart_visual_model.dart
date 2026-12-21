import 'package:material_ui/material_ui.dart';

final class ChartVisualModel {
  ChartVisualModel({
    required this.kind,
    required this.state,
    required List<ChartVisualSeries> series,
    required this.primaryRange,
    required this.secondaryRange,
    required this.gaugeMinimum,
    required this.gaugeMaximum,
    required this.gaugeTarget,
    required List<String> warnings,
  }) : series = List<ChartVisualSeries>.unmodifiable(series),
       warnings = List<String>.unmodifiable(warnings);

  final String kind;
  final String state;
  final List<ChartVisualSeries> series;
  final ChartVisualRange? primaryRange;
  final ChartVisualRange? secondaryRange;
  final double? gaugeMinimum;
  final double? gaugeMaximum;
  final double? gaugeTarget;
  final List<String> warnings;

  String get accessibleSummary {
    final parts = <String>[kind + ' chart, ' + state + '.'];
    if (kind == 'gauge') {
      if (gaugeMinimum != null) {
        parts.add('Minimum ' + gaugeMinimum!.toStringAsPrecision(4) + '.');
      }
      if (gaugeMaximum != null) {
        parts.add('Maximum ' + gaugeMaximum!.toStringAsPrecision(4) + '.');
      }
      if (gaugeTarget != null) {
        parts.add('Target ' + gaugeTarget!.toStringAsPrecision(4) + '.');
      }
    }
    for (final entry in series) {
      final shown = entry.points
          .take(20)
          .map((point) {
            final value = point.displayValue ?? 'blank';
            return _short(point.category) + ': ' + _short(value);
          })
          .join('; ');
      final suffix = entry.points.length > 20
          ? '; ' + (entry.points.length - 20).toString() + ' additional points'
          : '';
      final scale = kind == 'combo' ? ' on ${entry.axis} scale' : '';
      parts.add(_short(entry.label) + scale + ': ' + shown + suffix);
    }
    if (warnings.isNotEmpty) parts.add(warnings.map(_short).join('; '));
    return parts.join(' ');
  }
}

final class ChartVisualSeries {
  ChartVisualSeries({
    required this.id,
    required this.label,
    required this.renderKind,
    required this.axis,
    required List<ChartVisualPoint> points,
  }) : points = List<ChartVisualPoint>.unmodifiable(points);

  final String id;
  final String label;
  final String renderKind;
  final String axis;
  final List<ChartVisualPoint> points;
}

final class ChartVisualPoint {
  const ChartVisualPoint({
    required this.category,
    required this.value,
    required this.displayValue,
    required this.sourceRow,
  });

  final String category;
  final double? value;
  final String? displayValue;
  final int sourceRow;
}

/// Short tooltip text derived only from a projected chart point.
String chartPointTooltipMessage(
  ChartVisualSeries series,
  ChartVisualPoint point,
) {
  final category = point.category.length <= 128
      ? point.category
      : '${point.category.substring(0, 125)}...';
  final value = point.displayValue ?? 'blank';
  final label = series.label.length <= 128
      ? series.label
      : '${series.label.substring(0, 125)}...';
  return '$label, $category: $value';
}

final class ChartVisualRange {
  const ChartVisualRange(this.minimum, this.maximum);

  final double? minimum;
  final double? maximum;
}

String _short(String value) =>
    value.length <= 128 ? value : value.substring(0, 125) + '...';

final class ChartPalette {
  static const List<Color> _colors = <Color>[
    Color(0xFF2463EB),
    Color(0xFF0F766E),
    Color(0xFFB45309),
    Color(0xFF7C3AED),
    Color(0xFFBE123C),
    Color(0xFF4D7C0F),
    Color(0xFF0369A1),
    Color(0xFF9333EA),
  ];

  static Color colorAt(int index) => _colors[index % _colors.length];
}
