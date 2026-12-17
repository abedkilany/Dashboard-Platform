import 'package:flutter/material.dart';

import 'chart_cartesian_painter.dart';
import 'chart_pie_gauge_painter.dart';
import 'chart_visual_model.dart';

/// Dependency-free painter for the validated, bounded chart payload.
final class ChartPainter extends CustomPainter {
  const ChartPainter(this.model, this.textDirection);

  final ChartVisualModel model;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    if (model.kind == 'pie' || model.kind == 'donut') {
      paintPieChart(model, canvas, size, model.kind == 'donut');
    } else if (model.kind == 'gauge') {
      paintGaugeChart(model, canvas, size);
    } else {
      paintCartesianChart(model, canvas, size, textDirection);
    }
  }

  @override
  bool shouldRepaint(covariant ChartPainter oldDelegate) =>
      oldDelegate.model != model || oldDelegate.textDirection != textDirection;
}
