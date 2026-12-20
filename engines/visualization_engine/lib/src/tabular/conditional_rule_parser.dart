import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'conditional_rule_exception.dart';
import 'conditional_rule_types.dart';

List<ConditionalRule> parseConditionalRules(ContractPayload payload) {
  if (payload.schemaVersion != 1) {
    throw const ConditionalRuleException(
      'Unsupported conditional rule version.',
    );
  }
  _checkKeys(payload.fields, const <String>{'match', 'rules'}, 'rule set');
  final matching = payload.fields['match'];
  if (matching != null && matching != 'first') {
    throw const ConditionalRuleException(
      'Only first-match rule evaluation is supported.',
    );
  }
  final rawRules = payload.fields['rules'];
  if (rawRules is! List || rawRules.length > 512) {
    throw const ConditionalRuleException(
      'rules must be a list of at most 512 entries.',
    );
  }
  final ids = <String>{};
  final perColumn = <String, int>{};
  final rules = <ConditionalRule>[];
  for (var index = 0; index < rawRules.length; index++) {
    final raw = rawRules[index];
    if (raw is! Map<dynamic, dynamic>) {
      throw const ConditionalRuleException('Each rule must be an object.');
    }
    _checkKeys(raw, const <String>{
      'id',
      'columnId',
      'priority',
      'operator',
      'threshold',
      'style',
    }, 'rule');
    final rule = _parseRule(raw, index);
    if (!ids.add(rule.id)) {
      throw ConditionalRuleException('Duplicate rule id: ${rule.id}.');
    }
    final count = (perColumn[rule.columnId] ?? 0) + 1;
    if (count > 64) {
      throw ConditionalRuleException(
        'A column cannot have more than 64 conditional rules: ${rule.columnId}.',
      );
    }
    perColumn[rule.columnId] = count;
    rules.add(rule);
  }
  rules.sort((left, right) {
    final priority = left.priority.compareTo(right.priority);
    return priority != 0
        ? priority
        : left.sourceOrder.compareTo(right.sourceOrder);
  });
  return rules;
}

ConditionalRule _parseRule(Map<dynamic, dynamic> raw, int sourceOrder) {
  final id = raw['id'];
  final columnId = raw['columnId'];
  final priority = raw['priority'];
  if (id is! String ||
      id.trim().isEmpty ||
      columnId is! String ||
      columnId.trim().isEmpty ||
      priority is! int) {
    throw const ConditionalRuleException(
      'Rule id, columnId, and integer priority are required.',
    );
  }
  final operatorName = raw['operator'];
  if (operatorName is! String) {
    throw const ConditionalRuleException('Rule operator must be a string.');
  }
  final operators = ConditionalOperator.values.where(
    (candidate) => candidate.name == operatorName,
  );
  if (operators.isEmpty) {
    throw ConditionalRuleException(
      'Unsupported conditional operator: $operatorName.',
    );
  }
  final operator = operators.first;
  final rawThreshold = raw['threshold'];
  final nullCheck =
      operator == ConditionalOperator.isNull ||
      operator == ConditionalOperator.isNotNull;
  if (nullCheck && rawThreshold != null) {
    throw const ConditionalRuleException(
      'Null checks cannot include a threshold.',
    );
  }
  if (!nullCheck && rawThreshold == null) {
    throw const ConditionalRuleException('A typed threshold is required.');
  }
  final threshold = rawThreshold == null ? null : _typedValue(rawThreshold);
  if (threshold is NullValue) {
    throw const ConditionalRuleException(
      'Use isNull/isNotNull rather than a null threshold.',
    );
  }
  return ConditionalRule(
    id: id,
    columnId: columnId,
    priority: priority,
    operator: operator,
    threshold: threshold,
    style: _parseStyle(raw['style']),
    sourceOrder: sourceOrder,
  );
}

ConditionalStyle _parseStyle(Object? raw) {
  if (raw is! Map<dynamic, dynamic> || raw.isEmpty) {
    throw const ConditionalRuleException('Rule style must contain a color.');
  }
  _checkKeys(raw, const <String>{'textColor', 'fillColor'}, 'style');
  final textColor = raw['textColor'];
  final fillColor = raw['fillColor'];
  if (textColor == null && fillColor == null) {
    throw const ConditionalRuleException('Rule style must contain a color.');
  }
  if ((textColor != null && !_isColor(textColor)) ||
      (fillColor != null && !_isColor(fillColor))) {
    throw const ConditionalRuleException(
      'Conditional colors must be #RRGGBB hex values.',
    );
  }
  return ConditionalStyle(
    textColor: textColor as String?,
    fillColor: fillColor as String?,
  );
}

bool _isColor(Object? value) =>
    value is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value);

TypedValue _typedValue(Object? raw) {
  if (raw is! Map<dynamic, dynamic>) {
    throw const ConditionalRuleException(
      'Threshold must be a tagged value object.',
    );
  }
  _checkKeys(raw, const <String>{'type', 'value'}, 'threshold');
  final type = raw['type'];
  final value = raw['value'];
  return switch (type) {
    'boolean' when value is bool => BooleanValue(value),
    'integer' when value is int => IntegerValue(value),
    'decimal' when value is String && value.length <= 512 => DecimalValue(
      value,
    ),
    'text' when value is String => TextValue(value),
    'dateTime' when value is String => DateTimeValue(_dateTime(value)),
    'date' when value is String => DateOnlyValue(value),
    'time' when value is String => TimeOnlyValue(value),
    _ => throw const ConditionalRuleException(
      'Invalid tagged threshold value.',
    ),
  };
}

DateTime _dateTime(String value) {
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw const ConditionalRuleException(
      'Date-time threshold must be ISO-8601.',
    );
  }
  return parsed;
}

void _checkKeys(
  Map<dynamic, dynamic> fields,
  Set<String> allowed,
  String label,
) {
  if (fields.keys.any((key) => key is! String || !allowed.contains(key))) {
    throw ConditionalRuleException('Unsupported $label field.');
  }
}
