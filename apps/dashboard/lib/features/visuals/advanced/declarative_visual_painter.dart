import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Paints the bounded built-in declarative mark profile. No code is evaluated.
abstract final class DeclarativeVisualPainter {
  static void paint(
    Canvas canvas,
    Size size,
    Map<String, Object?>? customVisual,
    Map<String, Color> customColors,
    Color baseColor,
  ) {
    if (customVisual?['schemaVersion'] != 1 ||
        customVisual?['profile'] != 'basic_marks_v1')
      return;
    final marks = customVisual?['marks'];
    if (marks is! List || marks.isEmpty || marks.length > 128) return;
    for (final raw in marks) {
      if (raw is! Map || raw['shape'] is! String) continue;
      final shape = raw['shape'] as String;
      final x = _unit(raw['x']);
      final y = _unit(raw['y']);
      if (x == null || y == null) continue;
      final fill = _customColor(raw['fill'], customColors);
      final stroke = _customColor(raw['stroke'], customColors);
      if (shape == 'rect') {
        final width = _unit(raw['width']);
        final height = _unit(raw['height']);
        if (width == null ||
            height == null ||
            width == 0 ||
            height == 0 ||
            x + width > 1 ||
            y + height > 1)
          continue;
        final rect = Rect.fromLTWH(
          x * size.width,
          y * size.height,
          width * size.width,
          height * size.height,
        );
        if (fill != null) canvas.drawRect(rect, Paint()..color = fill);
        if (stroke != null)
          canvas.drawRect(
            rect,
            Paint()
              ..color = stroke
              ..style = PaintingStyle.stroke,
          );
      } else if (shape == 'circle') {
        final radius = _unit(raw['radius']);
        if (radius == null ||
            radius == 0 ||
            x - radius < 0 ||
            y - radius < 0 ||
            x + radius > 1 ||
            y + radius > 1)
          continue;
        canvas.drawCircle(
          Offset(x * size.width, y * size.height),
          radius * math.min(size.width, size.height),
          Paint()..color = fill ?? baseColor,
        );
      } else if (shape == 'line') {
        final x2 = _unit(raw['x2']);
        final y2 = _unit(raw['y2']);
        final rawWidth = _number(raw['strokeWidth']) ?? 1;
        if (x2 == null ||
            y2 == null ||
            stroke == null ||
            rawWidth <= 0 ||
            rawWidth > 16)
          continue;
        canvas.drawLine(
          Offset(x * size.width, y * size.height),
          Offset(x2 * size.width, y2 * size.height),
          Paint()
            ..color = stroke
            ..strokeWidth = rawWidth,
        );
      } else if (shape == 'path') {
        final points = raw['points'];
        if (points is! List ||
            points.isEmpty ||
            points.length > 512 ||
            stroke == null)
          continue;
        final path = Path();
        var valid = true;
        for (var i = 0; i < points.length; i++) {
          final pair = points[i];
          if (pair is! List || pair.length != 2) {
            valid = false;
            break;
          }
          final px = _unit(pair[0]), py = _unit(pair[1]);
          if (px == null || py == null) {
            valid = false;
            break;
          }
          final point = Offset(px * size.width, py * size.height);
          if (i == 0) {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
        }
        if (valid)
          canvas.drawPath(
            path,
            Paint()
              ..color = stroke
              ..style = PaintingStyle.stroke,
          );
      } else if (shape == 'text') {
        final text = raw['text'];
        if (text is! String || text.length > 160) continue;
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(color: fill ?? baseColor),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: size.width * .5);
        painter.paint(canvas, Offset(x * size.width, y * size.height));
      }
    }
  }

  static Color? _customColor(Object? raw, Map<String, Color> customColors) {
    if (raw is! String) return null;
    final token = customColors[raw];
    if (token != null) return token;
    if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(raw)) return null;
    final value = int.tryParse(raw.substring(1), radix: 16);
    return value == null ? null : Color(0xFF000000 | value);
  }

  static double? _unit(Object? value) {
    final number = _number(value);
    if (number == null || number < 0 || number > 1) return null;
    return number;
  }

  static double? _number(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;
}
