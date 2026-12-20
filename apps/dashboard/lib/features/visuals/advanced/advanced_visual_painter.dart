import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'advanced_visual_geometry.dart';
import 'declarative_visual_painter.dart';

final class AdvancedVisualPainter extends CustomPainter {
  AdvancedVisualPainter({
    required this.kind,
    required this.points,
    required this.color,
    required this.gridColor,
    this.customVisual,
    this.customColors = const <String, Color>{},
  });

  final String kind;
  final List<Map<String, Object?>> points;
  final Color color;
  final Color gridColor;
  final Map<String, Object?>? customVisual;
  final Map<String, Color> customColors;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 1; i < 5; i++) {
      final y = size.height * i / 5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (points.isEmpty && kind != 'custom_declarative') return;
    switch (kind) {
      case 'waterfall':
        _waterfall(canvas, size);
        break;
      case 'funnel':
        _funnel(canvas, size);
        break;
      case 'scatter':
        _scatter(canvas, size);
        break;
      case 'treemap':
        _treemap(canvas, size);
        break;
      case 'map':
        _coordinateMap(canvas, size);
        break;
      case 'decomposition_tree':
        _tree(canvas, size);
        break;
      case 'custom_declarative':
        DeclarativeVisualPainter.paint(
          canvas,
          size,
          customVisual,
          customColors,
          color,
        );
        break;
      default:
        break;
    }
  }

  void _waterfall(Canvas canvas, Size size) {
    final ranges = <double>[];
    for (final point in points) {
      final start = _number(point['previousTotalProjection']);
      final end = _number(point['runningTotalProjection']);
      if (start != null && end != null)
        ranges
          ..add(start)
          ..add(end);
    }
    if (ranges.isEmpty) return;
    final minValue = math.min(0.0, ranges.reduce(math.min));
    final maxValue = math.max(0.0, ranges.reduce(math.max));
    final top = size.height * .08;
    final plotHeight = size.height * .82;
    double y(double value) =>
        top +
        (1 -
                advancedVisualUnitFraction(
                  value,
                  minimum: minValue,
                  maximum: maxValue,
                )) *
            plotHeight;
    final baseline = y(0);
    canvas.drawLine(
      Offset(0, baseline),
      Offset(size.width, baseline),
      Paint()..color = gridColor,
    );
    final gap = size.width / points.length;
    for (var i = 0; i < points.length; i++) {
      final start = _number(points[i]['previousTotalProjection']);
      final end = _number(points[i]['runningTotalProjection']);
      if (start == null || end == null) continue;
      canvas.drawRect(
        Rect.fromLTRB(
          i * gap + gap * .15,
          math.min(y(start), y(end)),
          (i + 1) * gap - gap * .15,
          math.max(y(start), y(end)),
        ),
        Paint()..color = color,
      );
    }
  }

  void _funnel(Canvas canvas, Size size) {
    final values = points
        .map((p) => _number(p['value']))
        .whereType<double>()
        .toList();
    if (values.isEmpty) return;
    final maxValue = values.reduce(math.max);
    if (maxValue <= 0) return;
    final rowHeight = size.height / points.length;
    for (var i = 0; i < points.length; i++) {
      final value = _number(points[i]['value']);
      if (value == null) continue;
      final width = size.width * value / maxValue;
      final left = (size.width - width) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, i * rowHeight + 2, width, rowHeight - 4),
          const Radius.circular(3),
        ),
        Paint()
          ..color = color.withValues(alpha: .85 - (i / points.length) * .35),
      );
    }
  }

  void _scatter(Canvas canvas, Size size) {
    final valid = points
        .where((p) => _number(p['x']) != null && _number(p['value']) != null)
        .toList();
    if (valid.isEmpty) return;
    final xs = valid.map((p) => _number(p['x'])!).toList();
    final ys = valid.map((p) => _number(p['value'])!).toList();
    final minX = xs.reduce(math.min), maxX = xs.reduce(math.max);
    final minY = ys.reduce(math.min), maxY = ys.reduce(math.max);
    for (final point in valid) {
      final x = _normalize(_number(point['x'])!, minX, maxX);
      final y = _normalize(_number(point['value'])!, minY, maxY);
      canvas.drawCircle(
        Offset(x * size.width, size.height - y * size.height),
        4,
        Paint()..color = color,
      );
    }
  }

  void _treemap(Canvas canvas, Size size) {
    final valid = points.where((p) => (_number(p['value']) ?? 0) > 0).toList();
    if (valid.isEmpty) return;
    // Scale each finite weight before summing so a valid collection near the
    // largest finite double cannot overflow its total to infinity.
    final maximum = valid
        .map((point) => _number(point['value'])!)
        .reduce(math.max);
    if (maximum <= 0) return;
    final scaledTotal = valid.fold<double>(
      0,
      (sum, point) => sum + _number(point['value'])! / maximum,
    );
    if (!scaledTotal.isFinite || scaledTotal <= 0) return;
    var left = 0.0;
    for (final point in valid) {
      final width =
          size.width * (_number(point['value'])! / maximum) / scaledTotal;
      canvas.drawRect(
        Rect.fromLTWH(left + 1, 1, math.max(0, width - 2), size.height - 2),
        Paint()
          ..color = color.withValues(alpha: .35 + .55 * (width / size.width)),
      );
      left += width;
    }
  }

  void _coordinateMap(Canvas canvas, Size size) {
    final pointPaint = Paint()..color = color;
    for (final point in points) {
      final latitude = _number(point['latitude']);
      final longitude = _number(point['longitude']);
      if (latitude == null || longitude == null) continue;
      final x = (longitude + 180) / 360 * size.width;
      final y = (90 - latitude) / 180 * size.height;
      canvas.drawCircle(Offset(x, y), 4, pointPaint);
    }
  }

  void _tree(Canvas canvas, Size size) {
    final maxDepth = points.fold<int>(1, (depth, point) {
      final path = point['path'];
      return path is List ? math.max(depth, path.length) : depth;
    });
    final boxHeight = math.min(24.0, size.height / points.length);
    for (var i = 0; i < points.length; i++) {
      final path = points[i]['path'];
      final depth = path is List ? path.length : 1;
      final left = (depth - 1) * size.width / maxDepth;
      final width = size.width / maxDepth - 4;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, i * boxHeight, width, boxHeight - 2),
          const Radius.circular(3),
        ),
        Paint()..color = color.withValues(alpha: .45 + .45 * depth / maxDepth),
      );
    }
  }

  static double? _number(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    return null;
  }

  static double _normalize(double value, double min, double max) =>
      advancedVisualUnitFraction(value, minimum: min, maximum: max);

  @override
  bool shouldRepaint(covariant AdvancedVisualPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.points != points ||
      oldDelegate.color != color ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.customVisual != customVisual ||
      oldDelegate.customColors != customColors;
}
