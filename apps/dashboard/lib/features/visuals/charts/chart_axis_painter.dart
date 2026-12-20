import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'chart_geometry.dart';
import 'chart_number_format.dart';
import 'chart_visual_model.dart';

({double minimum, double maximum}) resolveAxisRange(
  ChartVisualModel model,
  String axis,
  bool includeZero,
) {
  final configured = axis == 'secondary'
      ? model.secondaryRange
      : model.primaryRange;
  final values = model.series
      .where((series) => series.axis == axis)
      .expand((series) => series.points)
      .map((point) => point.value)
      .whereType<double>()
      .toList();
  if (values.isEmpty) return (minimum: 0, maximum: 1);
  var minimum = configured?.minimum ?? values.reduce(math.min);
  var maximum = configured?.maximum ?? values.reduce(math.max);
  if (includeZero) {
    minimum = math.min(minimum, 0);
    maximum = math.max(maximum, 0);
  }
  if (minimum == maximum) {
    final padding = minimum == 0 ? 1 : minimum.abs() * 0.1;
    minimum -= padding;
    maximum += padding;
  }
  return (minimum: minimum, maximum: maximum);
}

void paintChartAxes(
  ChartVisualModel model,
  Canvas canvas,
  Rect plot,
  ({double minimum, double maximum}) primary,
  ({double minimum, double maximum}) secondary,
  bool horizontalBars,
  TextDirection direction,
  Locale locale,
) {
  final tickPaint = Paint()
    ..color = const Color(0xFFE5E7EB)
    ..strokeWidth = 1;
  final labelStyle = const TextStyle(color: Color(0xFF374151), fontSize: 10);
  for (var tick = 0; tick <= 4; tick++) {
    final fraction = tick / 4;
    final value = interpolateChartNumber(
      primary.minimum,
      primary.maximum,
      fraction,
    );
    if (horizontalBars) {
      final x = plot.left + plot.width * fraction;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), tickPaint);
      _paintLabel(
        canvas,
        formatChartAxisNumber(value, locale.languageCode),
        Offset(x, plot.bottom + 4),
        labelStyle,
        direction,
        alignCenter: true,
      );
    } else {
      final y = plot.bottom - plot.height * fraction;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), tickPaint);
      _paintLabel(
        canvas,
        formatChartAxisNumber(value, locale.languageCode),
        Offset(2, y - 7),
        labelStyle,
        direction,
      );
      if (model.series.any((series) => series.axis == 'secondary')) {
        final rightValue = interpolateChartNumber(
          secondary.minimum,
          secondary.maximum,
          fraction,
        );
        _paintLabel(
          canvas,
          formatChartAxisNumber(rightValue, locale.languageCode),
          Offset(plot.right + 4, y - 7),
          labelStyle,
          direction,
        );
      }
    }
  }

  final categoryCount = model.series.first.points.length;
  final labels = model.series.first.points
      .map((point) => point.category)
      .toList();
  final slots = _labelSlots(categoryCount);
  for (final index in slots) {
    if (horizontalBars) {
      final y = plot.top + (index + 0.5) * plot.height / categoryCount;
      _paintLabel(
        canvas,
        _short(labels[index], 14),
        Offset(2, y - 7),
        labelStyle,
        direction,
      );
    } else {
      final x = categoryCount == 1
          ? plot.center.dx
          : plot.left + index * plot.width / (categoryCount - 1);
      _paintLabel(
        canvas,
        _short(labels[index], 14),
        Offset(x, plot.bottom + 18),
        labelStyle,
        direction,
        alignCenter: true,
      );
    }
  }
}

List<int> _labelSlots(int count) {
  if (count <= 12) return List<int>.generate(count, (index) => index);
  return List<int>.generate(12, (index) => (index * (count - 1) / 11).round());
}

void _paintLabel(
  Canvas canvas,
  String text,
  Offset offset,
  TextStyle style,
  TextDirection direction, {
  bool alignCenter = false,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: direction,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: 88);
  painter.paint(
    canvas,
    Offset(alignCenter ? offset.dx - painter.width / 2 : offset.dx, offset.dy),
  );
}

String _short(String value, int limit) =>
    value.length <= limit ? value : value.substring(0, limit - 1) + '…';
