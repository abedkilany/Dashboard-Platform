import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'conditional_values.dart';

enum ConditionalOperator {
  equal,
  notEqual,
  lessThan,
  lessOrEqual,
  greaterThan,
  greaterOrEqual,
  isNull,
  isNotNull,
}

final class ConditionalStyle {
  const ConditionalStyle({this.textColor, this.fillColor});

  final String? textColor;
  final String? fillColor;
}

final class ConditionalRule {
  const ConditionalRule({
    required this.id,
    required this.columnId,
    required this.priority,
    required this.operator,
    required this.threshold,
    required this.style,
    required this.sourceOrder,
  });

  final String id;
  final ColumnId columnId;
  final int priority;
  final ConditionalOperator operator;
  final TypedValue? threshold;
  final ConditionalStyle style;
  final int sourceOrder;

  bool matches(TypedValue value) {
    if (operator == ConditionalOperator.isNull) return value is NullValue;
    if (operator == ConditionalOperator.isNotNull) return value is! NullValue;
    final expected = threshold;
    if (expected == null) return false;
    final comparison = compareTypedValues(value, expected);
    return switch (operator) {
      ConditionalOperator.equal => comparison == 0,
      ConditionalOperator.notEqual => comparison != 0,
      ConditionalOperator.lessThan => comparison < 0,
      ConditionalOperator.lessOrEqual => comparison <= 0,
      ConditionalOperator.greaterThan => comparison > 0,
      ConditionalOperator.greaterOrEqual => comparison >= 0,
      ConditionalOperator.isNull || ConditionalOperator.isNotNull => false,
    };
  }
}
