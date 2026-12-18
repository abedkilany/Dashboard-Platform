import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'chart_geometry.dart';
import 'chart_visual_model.dart';

void paintChartShapes(
  ChartVisualModel model,
  Canvas canvas,
  Rect plot,
  ({double minimum, double maximum}) primary,
  ({double minimum, double maximum}) secondary,
) {
  final count = model.series.first.points.length;
  if (count == 0 ||
      model.series.any((series) => series.points.length != count)) {
    return;
  }
  final columns = model.series
      .where((series) => series.renderKind == 'column')
      .toList(growable: false);
  final bars = model.series
      .where((series) => series.renderKind == 'bar')
      .toList(growable: false);
  for (var index = 0; index < columns.length; index++) {
    _drawColumns(
      canvas,
      plot,
      columns[index],
      index,
      columns.length,
      count,
      _range(columns[index].axis, primary, secondary),
    );
  }
  for (var index = 0; index < bars.length; index++) {
    _drawBars(
      canvas,
      plot,
      bars[index],
      index,
      bars.length,
      count,
      _range(bars[index].axis, primary, secondary),
    );
  }
  for (var index = 0; index < model.series.length; index++) {
    final series = model.series[index];
    if (series.renderKind == 'line' || series.renderKind == 'area') {
      _drawLine(
        canvas,
        plot,
        series,
        _range(series.axis, primary, secondary),
        index,
        fill: series.renderKind == 'area',
      );
    }
  }
}

({double minimum, double maximum}) _range(
  String axis,
  ({double minimum, double maximum}) primary,
  ({double minimum, double maximum}) secondary,
) => axis == 'secondary' ? secondary : primary;

void _drawColumns(
  Canvas canvas,
  Rect plot,
  ChartVisualSeries series,
  int seriesIndex,
  int seriesCount,
  int categoryCount,
  ({double minimum, double maximum}) range,
) {
  final categoryWidth = plot.width / categoryCount;
  final groupWidth = categoryWidth * 0.76;
  final barWidth = groupWidth / seriesCount;
  final zeroY = _y(0, range, plot);
  for (var index = 0; index < categoryCount; index++) {
    final value = series.points[index].value;
    if (value == null) continue;
    final center = plot.left + (index + 0.5) * categoryWidth;
    final left = center - groupWidth / 2 + seriesIndex * barWidth;
    final top = _y(value, range, plot);
    canvas.drawRect(
      Rect.fromLTRB(
        left,
        math.min(top, zeroY),
        left + barWidth,
        math.max(top, zeroY),
      ),
      Paint()..color = ChartPalette.colorAt(seriesIndex),
    );
  }
}

void _drawBars(
  Canvas canvas,
  Rect plot,
  ChartVisualSeries series,
  int seriesIndex,
  int seriesCount,
  int categoryCount,
  ({double minimum, double maximum}) range,
) {
  final categoryHeight = plot.height / categoryCount;
  final groupHeight = categoryHeight * 0.76;
  final barHeight = groupHeight / seriesCount;
  final zeroX = _x(0, range, plot);
  for (var index = 0; index < categoryCount; index++) {
    final value = series.points[index].value;
    if (value == null) continue;
    final center = plot.top + (index + 0.5) * categoryHeight;
    final top = center - groupHeight / 2 + seriesIndex * barHeight;
    final end = _x(value, range, plot);
    canvas.drawRect(
      Rect.fromLTRB(
        math.min(zeroX, end),
        top,
        math.max(zeroX, end),
        top + barHeight,
      ),
      Paint()..color = ChartPalette.colorAt(seriesIndex),
    );
  }
}

void _drawLine(
  Canvas canvas,
  Rect plot,
  ChartVisualSeries series,
  ({double minimum, double maximum}) range,
  int colorIndex, {
  required bool fill,
}) {
  final points = series.points;
  if (points.isEmpty) return;
  final xAt = (int index) => points.length == 1
      ? plot.center.dx
      : plot.left + index * plot.width / (points.length - 1);
  final baseline = _y(0, range, plot);
  var segment = <Offset>[];
  void flush() {
    if (segment.length >= 2 && fill) {
      final area = Path()..moveTo(segment.first.dx, baseline);
      area.lineTo(segment.first.dx, segment.first.dy);
      for (final point in segment.skip(1)) {
        area.lineTo(point.dx, point.dy);
      }
      area
        ..lineTo(segment.last.dx, baseline)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..color = ChartPalette.colorAt(colorIndex).withValues(alpha: 0.16)
          ..style = PaintingStyle.fill,
      );
    }
    if (segment.length >= 2) {
      final line = Path()..moveTo(segment.first.dx, segment.first.dy);
      for (final point in segment.skip(1)) {
        line.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(
        line,
        Paint()
          ..color = ChartPalette.colorAt(colorIndex)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke,
      );
    } else if (segment.length == 1) {
      canvas.drawCircle(
        segment.single,
        3,
        Paint()..color = ChartPalette.colorAt(colorIndex),
      );
    }
    segment = <Offset>[];
  }

  for (var index = 0; index < points.length; index++) {
    final value = points[index].value;
    if (value == null) {
      flush();
    } else {
      segment.add(Offset(xAt(index), _y(value, range, plot)));
    }
  }
  flush();
}

double _x(double value, ({double minimum, double maximum}) range, Rect plot) =>
    plot.left +
    chartUnitFraction(
          value,
          minimum: range.minimum,
          maximum: range.maximum,
        ) *
        plot.width;

double _y(double value, ({double minimum, double maximum}) range, Rect plot) =>
    plot.bottom -
    chartUnitFraction(
          value,
          minimum: range.minimum,
          maximum: range.maximum,
        ) *
        plot.height;
