import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/advanced/advanced_visual_fixture_projector.dart';
import 'package:test/test.dart';

import 'advanced_visual_fixtures.dart';

void main() {
  group('advanced visual fixture projector', () {
    test(
      'waterfall keeps exact decimal running total and explicit null gaps',
      () {
        final spec = visual(
          type: 'waterfall',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'category', columnId: 'period'),
            VisualBinding(role: 'delta', columnId: 'amount'),
          ],
        );
        final input = batch(
          <QueryColumn>[column('period', 'text'), column('amount', 'decimal')],
          <List<TypedValue>>[
            const <TypedValue>[TextValue('Q1'), DecimalValue('0.10')],
            const <TypedValue>[TextValue('Q2'), DecimalValue('0.20')],
            const <TypedValue>[TextValue('Q3'), NullValue()],
          ],
        );

        final result = AdvancedVisualFixtureProjector.prepare(spec, input);
        final data = (result as EngineSuccess<VisualData>).value;
        expect(data.fields['state'], 'fixture');
        expect(data.fields['sourceProvenance'], 'unverified-query-batch');
        final series = data.fields['series']! as List<Map<String, Object?>>;
        final points = series.single['points']! as List<Map<String, Object?>>;
        expect(points[1]['runningTotal'], '0.3');
        expect(points[2]['value'], isNull);
        expect(points[2]['runningTotal'], '0.3');
      },
    );

    test(
      'funnel requires declared order and rejects duplicate or negative stages',
      () {
        final spec = visual(
          type: 'funnel',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'stage', columnId: 'stage'),
            VisualBinding(role: 'value', columnId: 'count'),
          ],
          style: const <String, Object?>{
            'stageOrder': <String>['Lead', 'Win'],
          },
        );
        final input = batch(
          <QueryColumn>[column('stage', 'text'), column('count', 'integer')],
          <List<TypedValue>>[
            const <TypedValue>[TextValue('Win'), IntegerValue(1)],
            const <TypedValue>[TextValue('Lead'), IntegerValue(3)],
          ],
        );

        final result = AdvancedVisualFixtureProjector.prepare(spec, input);
        final data = (result as EngineSuccess<VisualData>).value;
        final series = data.fields['series']! as List<Map<String, Object?>>;
        final points = series.single['points']! as List<Map<String, Object?>>;
        expect(points.map((point) => point['category']).toList(), <String>[
          'Lead',
          'Win',
        ]);

        final duplicate = batch(
          <QueryColumn>[column('stage', 'text'), column('count', 'integer')],
          <List<TypedValue>>[
            const <TypedValue>[TextValue('Lead'), IntegerValue(3)],
            const <TypedValue>[TextValue('Lead'), IntegerValue(2)],
          ],
        );
        final rejected = AdvancedVisualFixtureProjector.prepare(
          spec,
          duplicate,
        );
        expect(rejected, isA<EngineFailed<VisualData>>());
      },
    );

    test('scatter omits null coordinates and rejects projection overflow', () {
      final spec = visual(
        type: 'scatter',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'x', columnId: 'x'),
          VisualBinding(role: 'y', columnId: 'y'),
        ],
      );
      final input = batch(
        <QueryColumn>[column('x', 'decimal'), column('y', 'decimal')],
        <List<TypedValue>>[
          const <TypedValue>[DecimalValue('1.2'), DecimalValue('3.4')],
          const <TypedValue>[NullValue(), DecimalValue('2')],
        ],
      );
      final result = AdvancedVisualFixtureProjector.prepare(spec, input);
      final data = (result as EngineSuccess<VisualData>).value;
      final series = data.fields['series']! as List<Map<String, Object?>>;
      final points = series.single['points']! as List<Map<String, Object?>>;
      expect(points, hasLength(1));
      expect(
        (data.fields['warnings']! as List<String>).single,
        contains('Null scatter'),
      );

      final huge = batch(
        <QueryColumn>[column('x', 'decimal'), column('y', 'decimal')],
        <List<TypedValue>>[
          const <TypedValue>[
            DecimalValue('999999999999999999999999999999999999'),
            DecimalValue('1'),
          ],
        ],
      );
      expect(
        AdvancedVisualFixtureProjector.prepare(spec, huge),
        isA<EngineFailed<VisualData>>(),
      );
    });

    test(
      'treemap rejects negative weights and orders labels deterministically',
      () {
        final spec = visual(
          type: 'treemap',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'label', columnId: 'name'),
            VisualBinding(role: 'weight', columnId: 'weight'),
          ],
        );
        final input = batch(
          <QueryColumn>[column('name', 'text'), column('weight', 'integer')],
          <List<TypedValue>>[
            const <TypedValue>[TextValue('Z'), IntegerValue(2)],
            const <TypedValue>[TextValue('A'), IntegerValue(1)],
          ],
        );
        final result = AdvancedVisualFixtureProjector.prepare(spec, input);
        final data = (result as EngineSuccess<VisualData>).value;
        final series = data.fields['series']! as List<Map<String, Object?>>;
        final points = series.single['points']! as List<Map<String, Object?>>;
        expect(points.map((point) => point['category']).toList(), <String>[
          'A',
          'Z',
        ]);

        final negative = batch(
          <QueryColumn>[column('name', 'text'), column('weight', 'integer')],
          <List<TypedValue>>[
            const <TypedValue>[TextValue('A'), IntegerValue(-1)],
          ],
        );
        expect(
          AdvancedVisualFixtureProjector.prepare(spec, negative),
          isA<EngineFailed<VisualData>>(),
        );
      },
    );
  });
}
