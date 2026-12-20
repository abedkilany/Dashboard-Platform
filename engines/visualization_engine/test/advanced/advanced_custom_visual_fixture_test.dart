import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/advanced/advanced_visual_fixture_projector.dart';
import 'package:test/test.dart';

import 'advanced_visual_fixtures.dart';

void main() {
  test(
    'safe declarative grammar is returned as fixture-only renderer data',
    () {
      final spec = visual(
        type: 'custom_declarative',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'value', columnId: 'amount'),
        ],
        style: const <String, Object?>{
          'customVisual': <String, Object?>{
            'schemaVersion': 1,
            'profile': 'basic_marks_v1',
            'accessibilityLabel': 'Static mark fixture',
            'marks': <Map<String, Object?>>[
              <String, Object?>{
                'shape': 'rect',
                'x': 0.1,
                'y': 0.1,
                'width': 0.4,
                'height': 0.5,
                'fill': 'theme:primary',
              },
            ],
          },
        },
      );
      final input = batch(
        <QueryColumn>[column('amount', 'decimal')],
        const <List<TypedValue>>[
          <TypedValue>[DecimalValue('12.50')],
        ],
      );
      final result = AdvancedVisualFixtureProjector.prepare(spec, input);
      final data = (result as EngineSuccess<VisualData>).value;
      expect(data.fields['state'], 'fixture');
      expect(data.fields['customVisual'], spec.style.fields['customVisual']);
      expect(data.fields['state'], isNot('ready'));
    },
  );

  test('fixture and live preparation states remain distinct', () {
    final spec = visual(
      type: 'custom_declarative',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'value', columnId: 'amount'),
      ],
      style: const <String, Object?>{
        'customVisual': <String, Object?>{
          'schemaVersion': 1,
          'profile': 'basic_marks_v1',
          'accessibilityLabel': 'Live safe marks',
          'encodings': <String, Object?>{'y': 'value'},
          'marks': <Map<String, Object?>>[
            <String, Object?>{
              'shape': 'circle',
              'x': 0.5,
              'y': 0.5,
              'radius': 0.1,
              'columnRole': 'value',
            },
          ],
        },
      },
    );
    final input = batch(
      <QueryColumn>[column('amount', 'decimal')],
      const <List<TypedValue>>[
        <TypedValue>[DecimalValue('12.50')],
      ],
    );

    final fixture = AdvancedVisualFixtureProjector.prepare(
      spec,
      input,
    ) as EngineSuccess<VisualData>;
    final prepared = AdvancedVisualProjector.prepareAuthorizedBatch(
      spec,
      input,
    ) as EngineSuccess<VisualData>;

    expect(fixture.value.fields['state'], 'fixture');
    expect(prepared.value.fields['state'], 'ready');
    expect(
      prepared.value.fields['customVisual'],
      spec.style.fields['customVisual'],
    );
  });
}
