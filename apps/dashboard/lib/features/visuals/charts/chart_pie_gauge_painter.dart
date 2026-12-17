import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'chart_visual_model.dart';

void paintPieChart(
  ChartVisualModel model,
  Canvas canvas,
  Size size,
  bool donut,
) {
  final values = model.series.single.points
      .map((point) => point.value)
      .toList(growable: false);
  if (values.any((value) => value != null && value < 0)) return;
  final maximum = values.fold<double>(0, (maxValue, value) {
    final current = value ?? 0;
    return current > maxValue ? current : maxValue;
  });
  if (maximum == 0) return;
  final normalized = values.map((value) => (value ?? 0) / maximum).toList();
  final total = normalized.fold<double>(0, (sum, value) => sum + value);
  if (!total.isFinite || total <= 0) return;
  final diameter = math.min(size.width, size.height) - 24;
  if (diameter <= 0) return;
  final rect = Rect.fromCenter(
    center: Offset(size.width / 2, size.height / 2),
    width: diameter,
    height: diameter,
  );
  var start = -math.pi / 2;
  for (var index = 0; index < normalized.length; index++) {
    final sweep = normalized[index] / total * math.pi * 2;
    canvas.drawArc(
      rect,
      start,
      sweep,
      true,
      Paint()..color = ChartPalette.colorAt(index),
    );
    start += sweep;
  }
  if (donut) {
    canvas.drawCircle(
      rect.center,
      rect.width * 0.27,
      Paint()..blendMode = BlendMode.clear,
    );
  }
}

void paintGaugeChart(ChartVisualModel model, Canvas canvas, Size size) {
  final minimum = model.gaugeMinimum;
  final maximum = model.gaugeMaximum;
  final value = model.series.single.points.length == 1
      ? model.series.single.points.single.value
      : null;
  if (minimum == null || maximum == null || value == null) return;
  final diameter = math.min(size.width, size.height) * 0.82;
  final rect = Rect.fromCenter(
    center: Offset(size.width / 2, size.height * 0.72),
    width: diameter,
    height: diameter,
  );
  final track = Paint()
    ..color = const Color(0xFFE5E7EB)
    ..style = PaintingStyle.stroke
    ..strokeWidth = diameter * 0.12
    ..strokeCap = StrokeCap.butt;
  canvas.drawArc(rect, math.pi, math.pi, false, track);
  final fraction = ((value - minimum) / (maximum - minimum)).clamp(0.0, 1.0);
  canvas.drawArc(
    rect,
    math.pi,
    math.pi * fraction,
    false,
    Paint()
      ..color = ChartPalette.colorAt(0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = diameter * 0.12
      ..strokeCap = StrokeCap.butt,
  );
  final target = model.gaugeTarget;
  if (target != null) {
    final angle = math.pi + math.pi * (target - minimum) / (maximum - minimum);
    final center = rect.center;
    final inner = diameter * 0.37;
    final outer = diameter * 0.49;
    final direction = Offset(math.cos(angle), math.sin(angle));
    canvas.drawLine(
      center + direction * inner,
      center + direction * outer,
      Paint()
        ..color = const Color(0xFF111827)
        ..strokeWidth = 2,
    );
  }
  final valueLabel =
      model.series.single.points.single.displayValue ??
      value.toStringAsPrecision(4);
  _paintGaugeLabel(
    canvas,
    valueLabel,
    Offset(size.width / 2, rect.center.dy + 8),
    centered: true,
  );
  _paintGaugeLabel(
    canvas,
    'Min ' + minimum.toStringAsPrecision(4),
    Offset(rect.left, rect.center.dy + 18),
  );
  _paintGaugeLabel(
    canvas,
    'Max ' + maximum.toStringAsPrecision(4),
    Offset(rect.right, rect.center.dy + 18),
    centered: true,
  );
  if (target != null) {
    _paintGaugeLabel(
      canvas,
      'Target ' + target.toStringAsPrecision(4),
      Offset(size.width / 2, rect.center.dy + 34),
      centered: true,
    );
  }
}

void _paintGaugeLabel(
  Canvas canvas,
  String text,
  Offset offset, {
  bool centered = false,
}) {
  final label = TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(
        color: Color(0xFF111827),
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: 96);
  label.paint(
    canvas,
    Offset(centered ? offset.dx - label.width / 2 : offset.dx, offset.dy),
  );
}
