import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/tabular/conditional_rule_exception.dart';
import 'package:dashboard_visualization_engine/src/tabular/conditional_rule_set.dart';
import 'package:test/test.dart';

Map<String, Object?> rule({
  required String id,
  required String columnId,
  required int priority,
  required String operator,
  Object? threshold,
  Map<String, Object?> style = const <String, Object?>{'fillColor': '#FF0000'},
}) {
  return <String, Object?>{
    'id': id,
    'columnId': columnId,
    'priority': priority,
    'operator': operator,
    if (threshold != null) 'threshold': threshold,
    'style': style,
  };
}

ContractPayload payload(List<Object?> rules, {Map<String, Object?>? extra}) =>
    ContractPayload(
      schemaVersion: 1,
      fields: <String, Object?>{'match': 'first', 'rules': rules, ...?extra},
    );

void main() {
  group('conditional rule set', () {
    test('uses typed exact comparisons and stable first-match priority', () {
      final rules = ConditionalRuleSet.fromPayload(
        payload(<Object?>[
          rule(
            id: 'later',
            columnId: 'amount',
            priority: 20,
            operator: 'greaterThan',
            threshold: <String, Object?>{'type': 'decimal', 'value': '2.50'},
            style: const <String, Object?>{'fillColor': '#0000FF'},
          ),
          rule(
            id: 'earlier',
            columnId: 'amount',
            priority: 10,
            operator: 'greaterThan',
            threshold: <String, Object?>{'type': 'integer', 'value': 2},
          ),
        ]),
      );

      final style = rules.styleFor(
        'amount',
        const DecimalValue('2.5000000000001'),
      );
      expect(style?.fillColor, '#FF0000');
      expect(rules.styleFor('amount', const DecimalValue('2.5')), isNull);
    });

    test('handles null checks without treating null as zero', () {
      final rules = ConditionalRuleSet.fromPayload(
        payload(<Object?>[
          rule(
            id: 'missing',
            columnId: 'value',
            priority: 0,
            operator: 'isNull',
          ),
        ]),
      );

      expect(rules.styleFor('value', const NullValue())?.fillColor, '#FF0000');
      expect(rules.styleFor('value', const IntegerValue(0)), isNull);
    });

    test('rejects unknown payload, rule, threshold and style keys', () {
      expect(
        () => ConditionalRuleSet.fromPayload(
          payload(
            <Object?>[],
            extra: <String, Object?>{'fallback': 'run-code'},
          ),
        ),
        throwsA(isA<ConditionalRuleException>()),
      );
      expect(
        () => ConditionalRuleSet.fromPayload(
          payload(<Object?>[
            <String, Object?>{
              ...rule(
                id: 'bad-rule',
                columnId: 'amount',
                priority: 0,
                operator: 'equal',
                threshold: <String, Object?>{'type': 'integer', 'value': 3},
              ),
              'callback': 'unsafe',
            },
          ]),
        ),
        throwsA(isA<ConditionalRuleException>()),
      );
      expect(
        () => ConditionalRuleSet.fromPayload(
          payload(<Object?>[
            rule(
              id: 'bad-style',
              columnId: 'amount',
              priority: 0,
              operator: 'equal',
              threshold: <String, Object?>{'type': 'integer', 'value': 3},
              style: const <String, Object?>{
                'fillColor': '#000000',
                'opacity': 0.2,
              },
            ),
          ]),
        ),
        throwsA(isA<ConditionalRuleException>()),
      );
      expect(
        () => ConditionalRuleSet.fromPayload(
          payload(<Object?>[
            rule(
              id: 'bad-threshold',
              columnId: 'amount',
              priority: 0,
              operator: 'equal',
              threshold: <String, Object?>{
                'type': 'integer',
                'value': 3,
                'execute': true,
              },
            ),
          ]),
        ),
        throwsA(isA<ConditionalRuleException>()),
      );
    });

    test('rejects duplicate ids, excessive rules and invalid colors', () {
      final repeated = rule(
        id: 'same',
        columnId: 'amount',
        priority: 0,
        operator: 'isNull',
      );
      expect(
        () => ConditionalRuleSet.fromPayload(
          payload(<Object?>[repeated, repeated]),
        ),
        throwsA(isA<ConditionalRuleException>()),
      );
      final tooMany = List<Object?>.generate(
        65,
        (index) => rule(
          id: 'r$index',
          columnId: 'amount',
          priority: index,
          operator: 'isNull',
        ),
      );
      expect(
        () => ConditionalRuleSet.fromPayload(payload(tooMany)),
        throwsA(isA<ConditionalRuleException>()),
      );
      expect(
        () => ConditionalRuleSet.fromPayload(
          payload(<Object?>[
            rule(
              id: 'bad-color',
              columnId: 'amount',
              priority: 0,
              operator: 'isNull',
              style: const <String, Object?>{'textColor': 'red'},
            ),
          ]),
        ),
        throwsA(isA<ConditionalRuleException>()),
      );
    });

    test(
      'rejects decimal cell values and thresholds beyond the wire bound',
      () {
        final tooWide = List<String>.filled(513, '9').join();
        expect(
          () => ConditionalRuleSet.fromPayload(
            payload(<Object?>[
              rule(
                id: 'too-wide',
                columnId: 'amount',
                priority: 0,
                operator: 'equal',
                threshold: <String, Object?>{
                  'type': 'decimal',
                  'value': tooWide,
                },
              ),
            ]),
          ),
          throwsA(isA<ConditionalRuleException>()),
        );
        final rules = ConditionalRuleSet.fromPayload(
          payload(<Object?>[
            rule(
              id: 'bounded',
              columnId: 'amount',
              priority: 0,
              operator: 'equal',
              threshold: <String, Object?>{'type': 'integer', 'value': 1},
            ),
          ]),
        );
        expect(
          () => rules.styleFor('amount', DecimalValue(tooWide)),
          throwsA(isA<ConditionalRuleException>()),
        );
      },
    );
  });
}
