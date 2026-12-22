import 'package:dashboard_app/features/visuals/interaction/decomposition_tree_intent.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  final spec = VisualSpec(
    id: 'visual-1',
    type: 'decomposition_tree',
    bindings: const <VisualBinding>[
      VisualBinding(role: 'root_value', columnId: 'amount'),
      VisualBinding(role: 'dimension_1', columnId: 'region'),
    ],
    format: FormatSpec(schemaVersion: 1, fields: const <String, Object?>{}),
    style: VisualStyle(schemaVersion: 1, fields: const <String, Object?>{}),
    interaction: VisualInteraction(
      schemaVersion: 1,
      fields: const <String, Object?>{},
    ),
    revision: 1,
  );

  test('selection intent includes only declared typed node filters', () {
    final intent = DecompositionTreeIntent.fromNode(
      spec: spec,
      node: <String, Object?>{
        'nodeKey': 'dimension_111:text:4:West',
        'filters': <Map<String, Object?>>[
          <String, Object?>{
            'role': 'dimension_1',
            'columnId': 'region',
            'value': const TextValue('West'),
          },
        ],
      },
    );

    expect(intent, isNotNull);
    expect(intent!.schemaVersion, 1);
    expect(intent.fields['visualId'], 'visual-1');
    expect(intent.fields['nodeKey'], 'dimension_111:text:4:West');
    final filters = intent.fields['filters']! as List<Map<String, Object?>>;
    expect(filters.single['columnId'], 'region');
    expect(filters.single['operator'], 'equals');
    expect(filters.single['value'], const TextValue('West'));
  });

  test(
    'selection intent rejects forged roles, columns, duplicates and binary',
    () {
      Map<String, Object?> node(List<Map<String, Object?>> filters) =>
          <String, Object?>{'nodeKey': 'node-1', 'filters': filters};
      Map<String, Object?> filter({
        String role = 'dimension_1',
        String columnId = 'region',
        TypedValue value = const TextValue('West'),
      }) => <String, Object?>{
        'role': role,
        'columnId': columnId,
        'value': value,
      };

      expect(
        DecompositionTreeIntent.fromNode(
          spec: spec,
          node: node(<Map<String, Object?>>[
            filter(role: 'secret', columnId: 'private'),
          ]),
        ),
        isNull,
      );
      expect(
        DecompositionTreeIntent.fromNode(
          spec: spec,
          node: node(<Map<String, Object?>>[filter(columnId: 'amount')]),
        ),
        isNull,
      );
      expect(
        DecompositionTreeIntent.fromNode(
          spec: spec,
          node: node(<Map<String, Object?>>[
            filter(),
            filter(role: 'dimension_1', columnId: 'region'),
          ]),
        ),
        isNull,
      );
      expect(
        DecompositionTreeIntent.fromNode(
          spec: spec,
          node: node(<Map<String, Object?>>[
            filter(value: BinaryValue(<int>[1, 2, 3])),
          ]),
        ),
        isNull,
      );
    },
  );
}
