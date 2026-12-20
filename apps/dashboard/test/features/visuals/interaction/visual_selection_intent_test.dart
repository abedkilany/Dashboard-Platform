import 'package:dashboard_app/features/visuals/interaction/decomposition_tree_intent.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

VisualSpec _spec({List<VisualBinding>? bindings}) => VisualSpec(
  id: 'visual-1',
  type: 'decomposition_tree',
  bindings:
      bindings ??
      const <VisualBinding>[
        VisualBinding(role: 'dimension_1', columnId: 'region'),
        VisualBinding(role: 'dimension_2', columnId: 'period'),
      ],
  format: FormatSpec(schemaVersion: 1, fields: const <String, Object?>{}),
  style: VisualStyle(schemaVersion: 1, fields: const <String, Object?>{}),
  interaction: VisualInteraction(
    schemaVersion: 1,
    fields: const <String, Object?>{},
  ),
  revision: 1,
);

void main() {
  test(
    'emits only typed values for bound columns in the frozen v1 envelope',
    () {
      final intent = VisualSelectionIntent.fromBoundValues(
        spec: _spec(),
        nodeKey: 'node-1',
        boundValues: const <String, TypedValue>{
          'dimension_1': TextValue('west'),
        },
      );

      expect(intent, isNotNull);
      expect(intent!.schemaVersion, 1);
      expect(intent.fields.keys.toSet(), <String>{
        'intent',
        'visualId',
        'nodeKey',
        'filters',
      });
      expect(intent.fields['intent'], 'visualSelection');
      expect(intent.fields['visualId'], 'visual-1');
      expect(intent.fields['nodeKey'], 'node-1');
      final filters = intent.fields['filters']! as List<Map<String, Object?>>;
      expect(filters, <Map<String, Object?>>[
        <String, Object?>{
          'columnId': 'region',
          'operator': 'equals',
          'value': const TextValue('west'),
        },
      ]);
    },
  );

  test(
    'rejects unbound roles, duplicate columns, binary, and oversized values',
    () {
      expect(
        VisualSelectionIntent.fromBoundValues(
          spec: _spec(),
          nodeKey: 'node-1',
          boundValues: const <String, TypedValue>{'unbound': TextValue('west')},
        ),
        isNull,
      );
      expect(
        VisualSelectionIntent.fromBoundValues(
          spec: _spec(
            bindings: const <VisualBinding>[
              VisualBinding(role: 'left', columnId: 'same'),
              VisualBinding(role: 'right', columnId: 'same'),
            ],
          ),
          nodeKey: 'node-1',
          boundValues: const <String, TypedValue>{
            'left': TextValue('a'),
            'right': TextValue('b'),
          },
        ),
        isNull,
      );
      expect(
        VisualSelectionIntent.fromBoundValues(
          spec: _spec(),
          nodeKey: 'node-1',
          boundValues: <String, TypedValue>{
            'dimension_1': BinaryValue(<int>[1, 2, 3]),
          },
        ),
        isNull,
      );
      expect(
        VisualSelectionIntent.fromBoundValues(
          spec: _spec(),
          nodeKey: 'node-1',
          boundValues: <String, TypedValue>{
            'dimension_1': TextValue(List<String>.filled(4097, 'x').join()),
          },
        ),
        isNull,
      );
    },
  );

  test('decomposition node filters must match the VisualSpec bindings', () {
    final result = DecompositionTreeIntent.fromNode(
      spec: _spec(),
      node: <String, Object?>{
        'nodeKey': 'node-1',
        'filters': <Map<String, Object?>>[
          <String, Object?>{
            'role': 'dimension_1',
            'columnId': 'secret',
            'value': const TextValue('west'),
          },
        ],
      },
    );
    expect(result, isNull);
  });

  test(
    'resolved selection envelope is safe to redelegate only for its visual',
    () {
      final intent = VisualSelectionIntent.fromBoundValues(
        spec: _spec(),
        nodeKey: 'node-1',
        boundValues: const <String, TypedValue>{
          'dimension_1': TextValue('west'),
        },
      )!;

      expect(
        VisualSelectionIntent.isValidResolvedIntent(
          intent,
          visualId: 'visual-1',
        ),
        isTrue,
      );
      expect(
        VisualSelectionIntent.isValidResolvedIntent(
          intent,
          visualId: 'different-visual',
        ),
        isFalse,
      );
    },
  );

  test(
    'resolved selection rejects forged envelope fields and unsafe values',
    () {
      FilterIntent intent({required TypedValue value, bool extra = false}) =>
          FilterIntent(
            schemaVersion: 1,
            fields: <String, Object?>{
              'intent': 'visualSelection',
              'visualId': 'visual-1',
              'nodeKey': 'node-1',
              'filters': <Map<String, Object?>>[
                <String, Object?>{
                  'columnId': 'region',
                  'operator': 'equals',
                  'value': value,
                },
              ],
              if (extra) 'providerMessage': 'must not pass through',
            },
          );

      expect(
        VisualSelectionIntent.isValidResolvedIntent(
          intent(value: const NullValue()),
          visualId: 'visual-1',
        ),
        isFalse,
      );
      expect(
        VisualSelectionIntent.isValidResolvedIntent(
          intent(value: const TextValue('west'), extra: true),
          visualId: 'visual-1',
        ),
        isFalse,
      );
    },
  );
}
