/// Declarative chart grammar draft owned by D08/W2.
///
/// The grammar intentionally contains no executable callback, expression, URL,
/// or source connection information. It binds only to columns already present
/// in a caller-verified QueryBatch. Authority and generation must be checked
/// by the production caller before this spec is prepared.
enum ChartKind { column, bar, line, area, pie, donut, combo, gauge }

enum ChartSeriesKind { column, bar, line, area }

enum ChartAxis { primary, secondary }

final class ChartSeriesSpec {
  const ChartSeriesSpec({
    required this.id,
    required this.label,
    required this.valueColumnId,
    this.kind,
    this.axis = ChartAxis.primary,
  });

  final String id;
  final String label;
  final String valueColumnId;

  /// Required for combo charts; otherwise the chart's kind determines rendering.
  final ChartSeriesKind? kind;
  final ChartAxis axis;
}

/// Optional explicit value range. Bounds must be finite and lower < upper.
final class ChartAxisRange {
  const ChartAxisRange({this.minimum, this.maximum});

  final double? minimum;
  final double? maximum;
}

/// A non-executable spec for cartesian, pie/donut and gauge visuals.
final class ChartSpec {
  ChartSpec({
    required this.kind,
    required List<ChartSeriesSpec> series,
    this.categoryColumnId,
    this.primaryRange,
    this.secondaryRange,
    this.gaugeMinimum,
    this.gaugeMaximum,
    this.gaugeTarget,
    this.pointBudget = 1000,
  }) : series = List<ChartSeriesSpec>.unmodifiable(series) {
    if (series.isEmpty || series.length > 8) {
      throw ArgumentError.value(
        series.length,
        'series',
        'Expected 1..8 series.',
      );
    }
    if (pointBudget < 2 || pointBudget > 2000) {
      throw ArgumentError.value(
        pointBudget,
        'pointBudget',
        'Expected a deterministic budget between 2 and 2000.',
      );
    }
    if (series.map((item) => item.id).toSet().length != series.length) {
      throw ArgumentError('Series identifiers must be unique.');
    }
    if (series.any(
      (item) =>
          item.id.isEmpty ||
          item.id.length > 128 ||
          item.label.isEmpty ||
          item.label.length > 256 ||
          item.valueColumnId.isEmpty ||
          item.valueColumnId.length > 256,
    )) {
      throw ArgumentError(
        'Series identifiers, labels, and bindings are bounded.',
      );
    }
    if (kind == ChartKind.gauge && series.length != 1) {
      throw ArgumentError('A gauge accepts exactly one value series.');
    }
    if (kind != ChartKind.gauge &&
        (categoryColumnId == null || categoryColumnId!.isEmpty)) {
      throw ArgumentError('A category column is required for this chart.');
    }
    if (categoryColumnId != null && categoryColumnId!.length > 256) {
      throw ArgumentError.value(categoryColumnId, 'categoryColumnId');
    }
    if (kind == ChartKind.combo && series.length < 2) {
      throw ArgumentError('A combo chart requires at least two series.');
    }
    if (kind == ChartKind.combo && series.any((item) => item.kind == null)) {
      throw ArgumentError('Each combo series must declare its rendering kind.');
    }
    if (kind != ChartKind.combo && series.any((item) => item.kind != null)) {
      throw ArgumentError('Per-series kinds are valid only for combo charts.');
    }
    if ((kind == ChartKind.pie || kind == ChartKind.donut) &&
        series.length != 1) {
      throw ArgumentError('Pie and donut charts accept one value series.');
    }
    if (kind == ChartKind.pie ||
        kind == ChartKind.donut ||
        kind == ChartKind.gauge) {
      if (series.any((item) => item.axis == ChartAxis.secondary)) {
        throw ArgumentError('Secondary axis is not supported for this chart.');
      }
    }
  }

  final ChartKind kind;
  final List<ChartSeriesSpec> series;
  final String? categoryColumnId;
  final ChartAxisRange? primaryRange;
  final ChartAxisRange? secondaryRange;
  final double? gaugeMinimum;
  final double? gaugeMaximum;
  final double? gaugeTarget;
  final int pointBudget;
}
