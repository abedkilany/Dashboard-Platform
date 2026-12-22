import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/interaction/decomposition_tree_intent.dart';
import 'package:test/test.dart';

void main() {
  test('selection intent carries only node-bound typed filter values', () {
    final intent = DecompositionTreeIntent.fromNode(
      visualId: 'visual-1',
      node: <String, Object?>{
        'nodeKey': 'node-1',
        'filters': <Map<String, Object?>>[
          <String, Object?>{
            'role': 'dimension_1',
            'columnId': 'region',
            'value': const TextValue('west'),
          },
        ],
      },
    );
    expect(intent, isNotNull);
    expect(intent!.schemaVersion, 1);
    expect(intent.fields['intent'], 'visualSelection');
    expect(intent.fields['visualId'], 'visual-1');
    expect(intent.fields['nodeKey'], 'node-1');
    final filters = intent.fields['filters']! as List<Map<String, Object?>>;
    expect(filters.single['columnId'], 'region');
    expect(filters.single['operator'], 'equals');
    expect(filters.single['value'], const TextValue('west'));
  });

  test('selection intent rejects missing or duplicate bindings', () {
    Map<String, Object?> node(List<Map<String, Object?>> filters) =>
        <String, Object?>{'nodeKey': 'n', 'filters': filters};
    Map<String, Object?> filter(String column) => <String, Object?>{
      'role': 'dimension_1',
      'columnId': column,
      'value': const TextValue('x'),
    };
    expect(
      DecompositionTreeIntent.fromNode(
        visualId: 'v',
        node: node(<Map<String, Object?>>[]),
      ),
      isNull,
    );
    expect(
      DecompositionTreeIntent.fromNode(
        visualId: 'v',
        node: node(<Map<String, Object?>>[filter('x'), filter('x')]),
      ),
      isNull,
    );
  });
}
