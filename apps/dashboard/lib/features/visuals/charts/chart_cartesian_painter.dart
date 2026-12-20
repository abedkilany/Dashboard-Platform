import 'package:material_ui/material_ui.dart';

import 'chart_axis_painter.dart';
import 'chart_shape_painter.dart';
import 'chart_visual_model.dart';

void paintCartesianChart(
  ChartVisualModel model,
  Canvas canvas,
  Size size,
  TextDirection direction,
  Locale locale,
) {
  final hasSecondary = model.series.any((series) => series.axis == 'secondary');
  final isHorizontalBar = model.kind == 'bar';
  final left = isHorizontalBar ? 88.0 : 48.0;
  final right = hasSecondary && !isHorizontalBar ? 48.0 : 12.0;
  final plot = Rect.fromLTWH(
    left,
    14,
    size.width - left - right,
    size.height - 44,
  );
  if (plot.width <= 0 || plot.height <= 0) return;

  final includeZero = model.series.any(
    (series) =>
        series.renderKind == 'bar' ||
        series.renderKind == 'column' ||
        series.renderKind == 'area',
  );
  final primary = resolveAxisRange(model, 'primary', includeZero);
  final secondary = resolveAxisRange(model, 'secondary', includeZero);
  paintChartAxes(
    model,
    canvas,
    plot,
    primary,
    secondary,
    isHorizontalBar,
    direction,
    locale,
  );
  paintChartShapes(model, canvas, plot, primary, secondary);
}
