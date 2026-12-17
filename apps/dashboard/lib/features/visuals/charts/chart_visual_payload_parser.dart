import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'chart_visual_model.dart';

ChartVisualModel parseChartVisualData(VisualSpec spec, VisualData data) {
  if (data.schemaVersion != 1 || data.fields['chartSchema'] != 1) {
    throw const FormatException('unsupported chart schema');
  }
  final kind = data.fields['kind'];
  final state = data.fields['state'];
  if (kind is! String ||
      !const <String>{
        'column',
        'bar',
        'line',
        'area',
        'pie',
        'donut',
        'combo',
        'gauge',
      }.contains(kind) ||
      spec.type != kind) {
    throw const FormatException('chart type does not match the visual');
  }
  if (state is! String ||
      !const <String>{'ready', 'empty', 'partial'}.contains(state)) {
    throw const FormatException('invalid chart state');
  }
  final rawSeries = data.fields['series'];
  if (rawSeries is! List<Object?> ||
      rawSeries.isEmpty ||
      rawSeries.length > 8) {
    throw const FormatException('invalid chart series list');
  }
  final series = rawSeries
      .map((raw) => _parseSeries(raw, kind))
      .toList(growable: false);
  if (series.map((item) => item.id).toSet().length != series.length) {
    throw const FormatException('duplicate chart series id');
  }
  final pointCounts = series.map((item) => item.points.length).toSet();
  if (pointCounts.length > 1) {
    throw const FormatException('series category counts do not match');
  }
  if ((kind == 'pie' || kind == 'donut') && series.length != 1) {
    throw const FormatException('pie and donut require one series');
  }
  if (kind == 'combo' && series.length < 2) {
    throw const FormatException('combo requires at least two series');
  }
  if (kind == 'gauge' &&
      (series.length != 1 || series.single.points.length > 1)) {
    throw const FormatException('gauge requires at most one value point');
  }
  if (kind == 'pie' || kind == 'donut') {
    if (series.single.points.any(
      (point) => point.value != null && point.value! < 0,
    )) {
      throw const FormatException('pie and donut values must be nonnegative');
    }
  }
  final options = _map(data.fields['options']);
  final primaryRange = _parseRange(options['primaryRange']);
  final secondaryRange = _parseRange(options['secondaryRange']);
  final minimum = _optionalFinite(options['gaugeMinimum']);
  final maximum = _optionalFinite(options['gaugeMaximum']);
  final target = _optionalFinite(options['gaugeTarget']);
  if (kind == 'gauge' &&
      (minimum == null ||
          maximum == null ||
          minimum >= maximum ||
          (target != null && (target < minimum || target > maximum)))) {
    throw const FormatException('invalid gauge range');
  }
  if (kind == 'gauge' &&
      series.single.points.isNotEmpty &&
      series.single.points.single.value != null &&
      (series.single.points.single.value! < minimum! ||
          series.single.points.single.value! > maximum!)) {
    throw const FormatException('gauge value is outside its range');
  }
  if (kind == 'combo' &&
      series.any((item) => item.axis == 'secondary') &&
      secondaryRange == null) {
    throw const FormatException(
      'secondary combo series requires its own range',
    );
  }
  if (kind == 'combo' &&
      series.any(
        (item) =>
            item.renderKind == 'bar' ||
            (item.axis == 'secondary' && item.renderKind == 'area'),
      )) {
    throw const FormatException('unsupported combo series orientation');
  }
  if (kind != 'combo' && series.any((item) => item.axis != 'primary')) {
    throw const FormatException('secondary axis is valid only for combo');
  }
  if (state == 'ready' &&
      !series.any((item) => item.points.any((point) => point.value != null))) {
    throw const FormatException('ready chart must contain a numeric point');
  }
  if (series.length > 1) {
    final categories = series.first.points.map((point) => point.category);
    for (final item in series.skip(1)) {
      if (!_sameCategories(categories, item.points)) {
        throw const FormatException('series category bindings do not align');
      }
    }
  }
  final warnings = data.fields['warnings'];
  if (warnings is! List<Object?> ||
      warnings.length > 32 ||
      warnings.any((item) => item is! String || item.length > 512)) {
    throw const FormatException('invalid chart warnings');
  }
  return ChartVisualModel(
    kind: kind,
    state: state,
    series: series,
    primaryRange: primaryRange,
    secondaryRange: secondaryRange,
    gaugeMinimum: minimum,
    gaugeMaximum: maximum,
    gaugeTarget: target,
    warnings: warnings.cast<String>(),
  );
}

bool _sameCategories(Iterable<String> first, List<ChartVisualPoint> other) {
  final values = first.toList(growable: false);
  if (values.length != other.length) return false;
  for (var index = 0; index < values.length; index++) {
    if (values[index] != other[index].category) return false;
  }
  return true;
}

ChartVisualSeries _parseSeries(Object? raw, String chartKind) {
  final fields = _map(raw);
  final id = fields['id'];
  final label = fields['label'];
  final renderKind = fields['renderKind'];
  final axis = fields['axis'];
  final rawPoints = fields['points'];
  if (id is! String ||
      id.isEmpty ||
      id.length > 128 ||
      label is! String ||
      label.length > 256 ||
      renderKind is! String ||
      axis is! String ||
      !const <String>{'primary', 'secondary'}.contains(axis) ||
      rawPoints is! List<Object?> ||
      rawPoints.length > 2000) {
    throw const FormatException('invalid chart series');
  }
  final allowedKinds = chartKind == 'combo'
      ? const <String>{'column', 'bar', 'line', 'area'}
      : <String>{chartKind};
  if (!allowedKinds.contains(renderKind)) {
    throw const FormatException('unsupported chart rendering kind');
  }
  final points = rawPoints
      .map((point) => _parsePoint(point))
      .toList(growable: false);
  if (points.map((point) => point.sourceRow).toSet().length != points.length) {
    throw const FormatException('duplicate chart source row');
  }
  return ChartVisualSeries(
    id: id,
    label: label,
    renderKind: renderKind,
    axis: axis,
    points: points,
  );
}

ChartVisualPoint _parsePoint(Object? raw) {
  final fields = _map(raw);
  final category = fields['category'];
  final rawValue = fields['value'];
  final displayValue = fields['displayValue'];
  final sourceRow = fields['sourceRow'];
  final value = rawValue == null ? null : _optionalFinite(rawValue);
  if (category is! String ||
      category.length > 512 ||
      (displayValue != null &&
          (displayValue is! String || displayValue.length > 512)) ||
      sourceRow is! int ||
      sourceRow < 0) {
    throw const FormatException('invalid chart point');
  }
  return ChartVisualPoint(
    category: category,
    value: value,
    displayValue: displayValue as String?,
    sourceRow: sourceRow,
  );
}

ChartVisualRange? _parseRange(Object? raw) {
  if (raw == null) return null;
  final fields = _map(raw);
  final minimum = _optionalFinite(fields['minimum']);
  final maximum = _optionalFinite(fields['maximum']);
  if ((fields['minimum'] != null && minimum == null) ||
      (fields['maximum'] != null && maximum == null) ||
      (minimum != null && maximum != null && minimum >= maximum)) {
    throw const FormatException('invalid chart range');
  }
  return ChartVisualRange(minimum, maximum);
}

double? _optionalFinite(Object? raw) {
  if (raw == null) return null;
  if (raw is! num || !raw.toDouble().isFinite) {
    throw const FormatException('expected a finite number');
  }
  return raw.toDouble();
}

Map<String, Object?> _map(Object? raw) {
  if (raw is! Map<Object?, Object?> || raw.keys.any((key) => key is! String)) {
    throw const FormatException('expected a string-keyed object');
  }
  return raw.cast<String, Object?>();
}
