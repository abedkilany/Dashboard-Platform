import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/advanced/advanced_visual_fixture_projector.dart';
import 'package:test/test.dart';

import 'advanced_visual_fixtures.dart';

void main() {
  test(
    'coordinate map accepts bounded explicit coordinates, not region geometry',
    () {
      final coordinateSpec = visual(
        type: 'map',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'latitude', columnId: 'lat'),
          VisualBinding(role: 'longitude', columnId: 'lon'),
        ],
      );
      final input = batch(
        <QueryColumn>[column('lat', 'decimal'), column('lon', 'decimal')],
        <List<TypedValue>>[
          const <TypedValue>[DecimalValue('37.5'), DecimalValue('-122.4')],
        ],
      );
      final result = AdvancedVisualFixtureProjector.prepare(
        coordinateSpec,
        input,
      );
      final data = (result as EngineSuccess<VisualData>).value;
      final series = data.fields['series']! as List<Map<String, Object?>>;
      final points = series.single['points']! as List<Map<String, Object?>>;
      expect(points.single['latitude'], 37.5);
      expect(points.single['longitude'], -122.4);
      expect(data.fields['state'], 'fixture');

      final regionSpec = visual(
        type: 'map',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'latitude', columnId: 'lat'),
          VisualBinding(role: 'longitude', columnId: 'lon'),
        ],
        style: const <String, Object?>{'mapMode': 'regions'},
      );
      expect(
        AdvancedVisualFixtureProjector.prepare(regionSpec, input),
        isA<EngineFailed<VisualData>>(),
      );
      final liveRegionResult =
          AdvancedVisualProjector.prepareAuthorizedBatch(regionSpec, input)
              as EngineFailed<VisualData>;
      expect(liveRegionResult.failure.code, 'offlineGeometryUnavailable');

      final unverifiedRegionSpec = visual(
        type: 'map',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'latitude', columnId: 'lat'),
          VisualBinding(role: 'longitude', columnId: 'lon'),
          VisualBinding(role: 'region', columnId: 'region'),
        ],
      );
      final unknownRegion = batch(
        <QueryColumn>[
          column('lat', 'decimal'),
          column('lon', 'decimal'),
          column('region', 'text'),
        ],
        const <List<TypedValue>>[
          <TypedValue>[
            DecimalValue('0'),
            DecimalValue('0'),
            TextValue('Atlantis'),
          ],
        ],
      );
      final rejected = AdvancedVisualFixtureProjector.prepare(
        unverifiedRegionSpec,
        unknownRegion,
      ) as EngineFailed<VisualData>;
      expect(rejected.failure.code, 'offlineGeometryUnavailable');
      final rejectedLiveRegion =
          AdvancedVisualProjector.prepareAuthorizedBatch(
                unverifiedRegionSpec,
                unknownRegion,
              )
              as EngineFailed<VisualData>;
      expect(rejectedLiveRegion.failure.code, 'offlineGeometryUnavailable');
    },
  );

  test(
    'decomposition tree aggregates exact decimals using typed framed paths',
    () {
      final spec = visual(
        type: 'decomposition_tree',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'root_value', columnId: 'amount'),
          VisualBinding(role: 'dimension_1', columnId: 'name'),
          VisualBinding(role: 'dimension_2', columnId: 'region'),
        ],
      );
      final input = batch(
        <QueryColumn>[
          column('amount', 'decimal'),
          column('name', 'text'),
          column('region', 'text'),
        ],
        <List<TypedValue>>[
          const <TypedValue>[
            DecimalValue('0.10'),
            TextValue('A'),
            TextValue('x|y'),
          ],
          const <TypedValue>[
            DecimalValue('0.20'),
            TextValue('A'),
            TextValue('x|y'),
          ],
          const <TypedValue>[
            DecimalValue('1'),
            TextValue('A|x'),
            TextValue('y'),
          ],
        ],
      );
      final result = AdvancedVisualFixtureProjector.prepare(spec, input);
      final data = (result as EngineSuccess<VisualData>).value;
      final series = data.fields['series']! as List<Map<String, Object?>>;
      final points = series.single['points']! as List<Map<String, Object?>>;
      final leaves = points
          .where((point) => (point['path']! as List).length == 2)
          .toList();
      expect(leaves, hasLength(2));
      expect(leaves.map((point) => point['displayValue']).toSet(), <String>{
        '0.3',
        '1',
      });

      final partial = AdvancedVisualProjector.prepareAuthorizedBatch(
        spec,
        batch(
          <QueryColumn>[
            column('amount', 'decimal'),
            column('name', 'text'),
            column('region', 'text'),
          ],
          const <List<TypedValue>>[
            <TypedValue>[
              DecimalValue('0.10'),
              TextValue('A'),
              TextValue('x|y'),
            ],
          ],
          partial: true,
        ),
      ) as EngineSuccess<VisualData>;
      final partialPoints =
          (partial.value.fields['series']! as List<Map<String, Object?>>)
              .single['points']! as List<Map<String, Object?>>;
      expect(partial.value.fields['state'], 'partial');
      expect(
        partialPoints.every(
          (point) => point['aggregationCompleteness'] == 'incomplete',
        ),
        isTrue,
      );
    },
  );
}
