part of 'chart_visual_payload_parser.dart';

bool _sameCategoriesAndRows(
  List<ChartVisualPoint> first,
  List<ChartVisualPoint> other,
) {
  if (first.length != other.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index].category != other[index].category ||
        first[index].sourceRow != other[index].sourceRow) {
      return false;
    }
  }
  return true;
}

ChartVisualSeries _parseSeries(Object? raw, String chartKind) {
  final fields = _map(raw);
  _expectKeys(fields, const <String>{
    'id',
    'label',
    'renderKind',
    'axis',
    'points',
  }, 'chart series');
  final id = fields['id'];
  final label = fields['label'];
  final renderKind = fields['renderKind'];
  final axis = fields['axis'];
  final rawPoints = fields['points'];
  if (id is! String ||
      id.isEmpty ||
      id.length > 128 ||
      label is! String ||
      label.isEmpty ||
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
  _expectKeys(fields, const <String>{
    'category',
    'value',
    'displayValue',
    'sourceRow',
  }, 'chart point');
  final category = fields['category'];
  final rawValue = fields['value'];
  final displayValue = fields['displayValue'];
  final sourceRow = fields['sourceRow'];
  final value = rawValue == null ? null : _optionalFinite(rawValue);
  final displayNumber = displayValue is String
      ? double.tryParse(displayValue)
      : null;
  if (category is! String ||
      category.length > 512 ||
      (displayValue != null &&
          (displayValue is! String || displayValue.length > 512)) ||
      sourceRow is! int ||
      sourceRow < 0 ||
      sourceRow > 1999 ||
      (value == null) != (displayValue == null) ||
      (displayValue is String &&
          (!RegExp(r'^-?(?:0|[1-9]\d*)(?:\.\d+)?$').hasMatch(displayValue) ||
              displayNumber == null ||
              !displayNumber.isFinite ||
              displayNumber != value))) {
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
  _expectKeys(fields, const <String>{'minimum', 'maximum'}, 'axis range');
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

void _expectKeys(
  Map<String, Object?> fields,
  Set<String> expected,
  String label,
) {
  if (fields.length != expected.length ||
      fields.keys.any((key) => !expected.contains(key))) {
    throw FormatException('$label contains missing or unknown fields');
  }
}
