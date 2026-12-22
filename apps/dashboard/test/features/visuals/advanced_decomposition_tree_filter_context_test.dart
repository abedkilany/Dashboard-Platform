import 'package:dashboard_app/features/visuals/advanced/advanced_decomposition_tree.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  final spec = VisualSpec(
    id: 'visual-1',
    type: 'decomposition_tree',
    bindings: const <VisualBinding>[
      VisualBinding(role: 'root_value', columnId: 'amount'),
      VisualBinding(role: 'dimension_1', columnId: 'region'),
      VisualBinding(role: 'dimension_2', columnId: 'team'),
    ],
    format: FormatSpec(schemaVersion: 1, fields: const <String, Object?>{}),
    style: VisualStyle(schemaVersion: 1, fields: const <String, Object?>{}),
    interaction: VisualInteraction(
      schemaVersion: 1,
      fields: <String, Object?>{},
    ),
    revision: 1,
  );

  final points = <Map<String, Object?>>[
    _node(
      key: 'root-west',
      parent: null,
      label: 'West',
      path: const <String>['West'],
      filters: const <Map<String, Object?>>[
        <String, Object?>{
          'role': 'dimension_1',
          'columnId': 'region',
          'value': TextValue('West'),
        },
      ],
    ),
    _node(
      key: 'west-sales',
      parent: 'root-west',
      label: 'Sales',
      path: const <String>['West', 'Sales'],
      filters: const <Map<String, Object?>>[
        <String, Object?>{
          'role': 'dimension_1',
          'columnId': 'region',
          'value': TextValue('West'),
        },
        <String, Object?>{
          'role': 'dimension_2',
          'columnId': 'team',
          'value': TextValue('Sales'),
        },
      ],
    ),
    _node(
      key: 'west-support',
      parent: 'root-west',
      label: 'Support',
      path: const <String>['West', 'Support'],
      filters: const <Map<String, Object?>>[
        <String, Object?>{
          'role': 'dimension_1',
          'columnId': 'region',
          'value': TextValue('West'),
        },
        <String, Object?>{
          'role': 'dimension_2',
          'columnId': 'team',
          'value': TextValue('Support'),
        },
      ],
    ),
    _node(
      key: 'sales-enterprise',
      parent: 'west-sales',
      label: 'Enterprise',
      path: const <String>['West', 'Sales', 'Enterprise'],
      filters: const <Map<String, Object?>>[
        <String, Object?>{
          'role': 'dimension_1',
          'columnId': 'region',
          'value': TextValue('West'),
        },
        <String, Object?>{
          'role': 'dimension_2',
          'columnId': 'team',
          'value': TextValue('Sales'),
        },
      ],
    ),
    _node(
      key: 'root-east',
      parent: null,
      label: 'East',
      path: const <String>['East'],
      filters: const <Map<String, Object?>>[
        <String, Object?>{
          'role': 'dimension_1',
          'columnId': 'region',
          'value': TextValue('East'),
        },
      ],
    ),
  ];

  test(
    'selecting a node publishes typed intent and limits display to subtree',
    () {
      final state = DecompositionTreeFilterState();
      final intent = state
          .select(spec: spec, point: points[1], points: points)!
          .intent;

      expect(intent.fields['intent'], 'visualSelection');
      expect(intent.fields['visualId'], spec.id);
      expect(intent.fields['nodeKey'], 'west-sales');
      expect(state.selected!.pathLabel, 'West › Sales');
      expect(state.restrict(points).map((point) => point['nodeKey']), <String>[
        'west-sales',
        'sales-enterprise',
      ]);
    },
  );

  test('clear removes active local context and restores the complete tree', () {
    final state = DecompositionTreeFilterState();
    state.select(spec: spec, point: points[1], points: points);
    expect(state.restrict(points), hasLength(2));

    state.clear();

    expect(state.selected, isNull);
    expect(state.restrict(points), points);
  });

  test(
    'forged node filter payloads do not create or replace local context',
    () {
      final state = DecompositionTreeFilterState();
      state.select(spec: spec, point: points[1], points: points);
      final active = state.selected;
      final forged = _node(
        key: 'forged',
        parent: null,
        label: 'Private',
        path: const <String>['Private'],
        filters: <Map<String, Object?>>[
          <String, Object?>{
            'role': 'dimension_1',
            'columnId': 'private-column',
            'value': TextValue('hidden'),
          },
        ],
      );

      expect(
        state.select(spec: spec, point: forged, points: [...points, forged]),
        isNull,
      );
      expect(state.selected, same(active));
      final binary = _node(
        key: 'binary-node',
        parent: null,
        label: 'Binary',
        path: const <String>['Binary'],
        filters: <Map<String, Object?>>[
          <String, Object?>{
            'role': 'dimension_1',
            'columnId': 'region',
            'value': BinaryValue(<int>[1, 2]),
          },
        ],
      );
      expect(
        state.select(spec: spec, point: binary, points: [...points, binary]),
        isNull,
      );
    },
  );
}

Map<String, Object?> _node({
  required String key,
  required String? parent,
  required String label,
  required List<String> path,
  required List<Map<String, Object?>> filters,
}) => <String, Object?>{
  'nodeKey': key,
  'parentKey': parent,
  'category': label,
  'path': path,
  'depth': path.length,
  'displayValue': '1.0',
  'filters': filters,
};
