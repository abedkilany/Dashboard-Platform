import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'conditional_rule_parser.dart';
import 'conditional_rule_types.dart';

/// Bounded, deterministic first-match rules; styling never changes cell values.
final class ConditionalRuleSet {
  ConditionalRuleSet._(List<ConditionalRule> rules)
    : rules = List<ConditionalRule>.unmodifiable(rules);

  factory ConditionalRuleSet.fromPayload(ContractPayload payload) =>
      ConditionalRuleSet._(parseConditionalRules(payload));

  final List<ConditionalRule> rules;

  ConditionalStyle? styleFor(ColumnId columnId, TypedValue value) {
    for (final rule in rules) {
      if (rule.columnId == columnId && rule.matches(value)) return rule.style;
    }
    return null;
  }
}
