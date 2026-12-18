import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'chart_visual_model.dart';

part 'chart_visual_payload_parser_helpers.dart';

ChartVisualModel parseChartVisualData(VisualSpec spec, VisualData data) {
  if (data.schemaVersion != 1 ||
      data.fields['chartSchema'] is! int ||
      data.fields['chartSchema'] != 1) {
    throw const FormatException('unsupported chart schema');
  }
  _expectKeys(
    data.fields,
    const <String>{
      'chartSchema',
      'kind',
      'state',
      'series',
      'options',
      'warnings',
    },
    'chart envelope',
  );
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
  _expectKeys(
    options,
    const <String>{
      'primaryRange',
      'secondaryRange',
      'gaugeMinimum',
      'gaugeMaximum',
      'gaugeTarget',
    },
    'chart options',
  );
  final primaryRange = _parseRange(options['primaryRange']);
  final secondaryRange = _parseRange(options['secondaryRange']);
  final minimum = _optionalFinite(options['gaugeMinimum']);
  final maximum = _optionalFinite(options['gaugeMaximum']);
  final target = _optionalFinite(options['gaugeTarget']);
  if (kind != 'combo' && secondaryRange != null) {
    throw const FormatException('secondary range is valid only for combo');
  }
  if ((kind == 'pie' || kind == 'donut' || kind == 'gauge') &&
      primaryRange != null) {
    throw const FormatException('axis ranges are invalid for this chart kind');
  }
  if (kind != 'gauge' &&
      (minimum != null || maximum != null || target != null)) {
    throw const FormatException('gauge options are valid only for gauges');
  }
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
      series.every((item) => item.axis != 'secondary') &&
      secondaryRange != null) {
    throw const FormatException(
      'secondary range requires a secondary combo series',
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
  if (state == 'empty' &&
      series.any((item) => item.points.any((point) => point.value != null)) &&
      !((kind == 'pie' || kind == 'donut') &&
          !series.single.points.any((point) => (point.value ?? 0) > 0))) {
    throw const FormatException('empty chart cannot contain plotted values');
  }
  if (series.length > 1) {
    for (final item in series.skip(1)) {
      if (!_sameCategoriesAndRows(series.first.points, item.points)) {
        throw const FormatException('series category bindings do not align');
      }
    }
  }
  final warnings = data.fields['warnings'];
  if (warnings is! List<Object?> ||
      warnings.length > 32 ||
      warnings.any(
        (item) => item is! String || item.isEmpty || item.length > 256,
      )) {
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
