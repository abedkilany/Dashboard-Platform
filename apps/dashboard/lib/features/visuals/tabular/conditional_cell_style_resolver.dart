import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'visual_cell_style.dart';
import 'visual_table_sort.dart';

/// Compiles a literal, typed conditional style set for table cell rendering.
///
/// Rules are ordered by ascending priority, then by their original position.
/// Each column is limited to 64 rules and styles can contain only literal
/// foreground/background colors; this payload never evaluates user code.
VisualCellStyleResolver compileConditionalCellStyles(VisualStyle style) {
  if (style.schemaVersion != 1) {
    throw const FormatException('Unsupported conditional style version.');
  }
  final fields = style.fields;
  if (fields.keys.any((key) => key != 'match' && key != 'rules') ||
      fields['match'] != 'first') {
    throw const FormatException(
      'Conditional styles require first-match rules.',
    );
  }
  final rawRules = fields['rules'];
  if (rawRules is! List || rawRules.length > 512) {
    throw const FormatException('Conditional style rules exceed the limit.');
  }

  final rules = <_CellStyleRule>[];
  final ids = <String>{};
  final perColumn = <ColumnId, int>{};
  for (var sourceOrder = 0; sourceOrder < rawRules.length; sourceOrder++) {
    final raw = rawRules[sourceOrder];
    if (raw is! Map<dynamic, dynamic> ||
        raw.keys.any(
          (key) =>
              key is! String ||
              !const <String>{
                'id',
                'columnId',
                'priority',
                'operator',
                'threshold',
                'style',
              }.contains(key),
        )) {
      throw const FormatException('Conditional rule has unsupported fields.');
    }
    final id = raw['id'];
    final columnId = raw['columnId'];
    final priority = raw['priority'];
    final operatorName = raw['operator'];
    if (id is! String ||
        id.trim().isEmpty ||
        columnId is! String ||
        columnId.trim().isEmpty ||
        priority is! int ||
        operatorName is! String ||
        !const <String>{
          'equal',
          'notEqual',
          'lessThan',
          'lessOrEqual',
          'greaterThan',
          'greaterOrEqual',
          'isNull',
          'isNotNull',
        }.contains(operatorName)) {
      throw const FormatException('Conditional rule fields are invalid.');
    }
    if (!ids.add(id)) {
      throw const FormatException(
        'Conditional rule identifiers must be unique.',
      );
    }
    final count = (perColumn[columnId] ?? 0) + 1;
    if (count > 64) {
      throw const FormatException(
        'A column cannot have more than 64 conditional rules.',
      );
    }
    perColumn[columnId] = count;

    final isNullCheck = operatorName == 'isNull' || operatorName == 'isNotNull';
    final rawThreshold = raw['threshold'];
    if ((isNullCheck && rawThreshold != null) ||
        (!isNullCheck && rawThreshold == null)) {
      throw const FormatException(
        'Conditional threshold does not match operator.',
      );
    }
    final threshold = isNullCheck ? null : _typedThreshold(rawThreshold);
    final rawStyle = raw['style'];
    if (rawStyle is! Map<dynamic, dynamic> ||
        rawStyle.isEmpty ||
        rawStyle.keys.any(
          (key) =>
              key is! String ||
              !const <String>{'textColor', 'fillColor'}.contains(key),
        )) {
      throw const FormatException('Conditional style must use literal colors.');
    }
    final textColor = rawStyle['textColor'];
    final fillColor = rawStyle['fillColor'];
    if ((textColor == null && fillColor == null) ||
        (textColor != null && !_isColor(textColor)) ||
        (fillColor != null && !_isColor(fillColor))) {
      throw const FormatException(
        'Conditional colors must use #RRGGBB literals.',
      );
    }
    rules.add(
      _CellStyleRule(
        columnId: columnId,
        priority: priority,
        sourceOrder: sourceOrder,
        operatorName: operatorName,
        threshold: threshold,
        style: VisualCellStyle(
          textColor: textColor as String?,
          fillColor: fillColor as String?,
        ),
      ),
    );
  }
  rules.sort((left, right) {
    final priority = left.priority.compareTo(right.priority);
    return priority != 0
        ? priority
        : left.sourceOrder.compareTo(right.sourceOrder);
  });
  final frozenRules = List<_CellStyleRule>.unmodifiable(rules);
  return (columnId, value) {
    for (final rule in frozenRules) {
      if (rule.columnId == columnId && rule.matches(value)) return rule.style;
    }
    return null;
  };
}

TypedValue _typedThreshold(Object? raw) {
  if (raw is! Map<dynamic, dynamic> ||
      raw.keys.any(
        (key) =>
            key is! String ||
            !const <String>{'type', 'value'}.contains(key),
      )) {
    throw const FormatException('Conditional threshold must be a typed value.');
  }
  final type = raw['type'];
  final value = raw['value'];
  final result = switch (type) {
    'boolean' when value is bool => BooleanValue(value),
    'integer' when value is int => IntegerValue(value),
    'decimal' when value is String => DecimalValue(value),
    'text' when value is String => TextValue(value),
    'dateTime' when value is String => DateTimeValue(_dateTime(value)),
    'date' when value is String => DateOnlyValue(value),
    'time' when value is String => TimeOnlyValue(value),
    _ => throw const FormatException('Conditional threshold type is invalid.'),
  };
  if (result is DecimalValue) _validateDecimal(result.value);
  if (result is IntegerValue && result.value.toString().length > 512) {
    throw const FormatException('Integer threshold exceeds the wire bound.');
  }
  return result;
}

DateTime _dateTime(String value) {
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw const FormatException('Date-time threshold must be ISO-8601.');
  }
  return parsed;
}

void _validateDecimal(String value) {
  if (value.length > 512 ||
      !RegExp(r'^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(value)) {
    throw const FormatException(
      'Decimal threshold is not canonical or bounded.',
    );
  }
}

bool _isColor(Object? value) =>
    value is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value);

final class _CellStyleRule {
  const _CellStyleRule({
    required this.columnId,
    required this.priority,
    required this.sourceOrder,
    required this.operatorName,
    required this.threshold,
    required this.style,
  });

  final ColumnId columnId;
  final int priority;
  final int sourceOrder;
  final String operatorName;
  final TypedValue? threshold;
  final VisualCellStyle style;

  bool matches(TypedValue value) {
    if (operatorName == 'isNull') return value is NullValue;
    if (operatorName == 'isNotNull') return value is! NullValue;
    final expected = threshold;
    if (expected == null || value is NullValue) return false;
    if (value is DecimalValue) {
      try {
        _validateDecimal(value.value);
      } on FormatException {
        return false;
      }
    }
    if (value is IntegerValue && value.value.toString().length > 512) {
      return false;
    }
    int comparison;
    try {
      comparison = compareVisualValues(value, expected);
    } on FormatException {
      return false;
    }
    return switch (operatorName) {
      'equal' => comparison == 0,
      'notEqual' => comparison != 0,
      'lessThan' => comparison < 0,
      'lessOrEqual' => comparison <= 0,
      'greaterThan' => comparison > 0,
      'greaterOrEqual' => comparison >= 0,
      _ => false,
    };
  }
}
