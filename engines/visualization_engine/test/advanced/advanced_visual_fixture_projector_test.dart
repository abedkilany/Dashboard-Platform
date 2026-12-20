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
        expect(data.fields['state'], 'fixture');
        final series = data.fields['series']! as List<Map<String, Object?>>;
        final points = series.single['points']! as List<Map<String, Object?>>;
        expect(points[1]['runningTotal'], '0.3');
        expect(points[2]['value'], isNull);
        expect(points[2]['runningTotal'], '0.3');
      },
    );

    test(
      'incomplete waterfall omits the page running total from tooltip data',
      () {
        final spec = visual(
          type: 'waterfall',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'category', columnId: 'period'),
            VisualBinding(role: 'delta', columnId: 'amount'),
          ],
        );
        final inputColumns = <QueryColumn>[
          column('period', 'text'),
          column('amount', 'decimal'),
        ];
        final inputRows = const <List<TypedValue>>[
          <TypedValue>[TextValue('Q1'), DecimalValue('0.10')],
        ];

        for (final incompleteBatch in <QueryBatch>[
          batch(inputColumns, inputRows, partial: true),
          batch(inputColumns, inputRows, continuation: 'next'),
        ]) {
          final result = AdvancedVisualProjector.prepareAuthorizedBatch(
            spec,
            incompleteBatch,
          ) as EngineSuccess<VisualData>;
          final points =
              (result.value.fields['series']! as List<Map<String, Object?>>)
                      .single['points']!
                  as List<Map<String, Object?>>;
          expect(result.value.fields['state'], 'partial');
          expect(points.single.containsKey('runningTotal'), isFalse);
          expect(points.single.containsKey('runningTotalProjection'), isTrue);
          expect(points.single['runningTotalCompleteness'], 'incomplete');
        }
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

    test(
      'partial funnel labels missing stages without claiming completeness',
      () {
        final spec = visual(
          type: 'funnel',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'stage', columnId: 'stage'),
            VisualBinding(role: 'value', columnId: 'count'),
          ],
          style: const <String, Object?>{
            'stageOrder': <String>['Lead', 'Won'],
          },
        );
        final columns = <QueryColumn>[
          column('stage', 'text'),
          column('count', 'integer'),
        ];
        final rows = const <List<TypedValue>>[
          <TypedValue>[TextValue('Lead'), IntegerValue(0)],
        ];

        final completeMissingStage =
            AdvancedVisualProjector.prepareAuthorizedBatch(
              spec,
              batch(columns, rows),
            ) as EngineFailed<VisualData>;
        expect(completeMissingStage.failure.code, 'invalidConfiguration');

        final partial = AdvancedVisualProjector.prepareAuthorizedBatch(
          spec,
          batch(columns, rows, partial: true),
        ) as EngineSuccess<VisualData>;
        final points =
            (partial.value.fields['series']! as List<Map<String, Object?>>)
                    .single['points']!
                as List<Map<String, Object?>>;
        expect(partial.value.fields['state'], 'partial');
        expect(points, hasLength(2));
        expect(points.last['category'], 'Won');
        expect(points.last['value'], isNull);
        expect(points.last['missing'], isTrue);
        expect(
          partial.value.fields['warnings'],
          contains(contains('declared funnel stages')),
        );

        final nullStageValue = AdvancedVisualProjector.prepareAuthorizedBatch(
          spec,
          batch(columns, const <List<TypedValue>>[
            <TypedValue>[TextValue('Lead'), NullValue()],
            <TypedValue>[TextValue('Won'), IntegerValue(1)],
          ]),
        ) as EngineSuccess<VisualData>;
        final nullValuePoints =
            (nullStageValue.value.fields['series']!
                        as List<Map<String, Object?>>)
                    .single['points']!
                as List<Map<String, Object?>>;
        expect(nullStageValue.value.fields['state'], 'ready');
        expect(nullValuePoints.first['value'], isNull);
        expect(
          nullStageValue.value.fields['warnings'],
          contains(contains('Missing funnel value')),
        );

        final invalidLabelSpec = visual(
          type: 'funnel',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'stage', columnId: 'stage'),
            VisualBinding(role: 'value', columnId: 'count'),
          ],
          style: <String, Object?>{
            'stageOrder': <String>[List<String>.filled(257, 'x').join()],
          },
        );
        final invalidLabel = AdvancedVisualProjector.prepareAuthorizedBatch(
          invalidLabelSpec,
          batch(columns, rows),
        ) as EngineFailed<VisualData>;
        expect(invalidLabel.failure.code, 'invalidConfiguration');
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
