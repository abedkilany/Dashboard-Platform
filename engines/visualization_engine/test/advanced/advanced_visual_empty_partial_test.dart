import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/advanced/advanced_visual_fixture_projector.dart';
import 'package:test/test.dart';

import 'advanced_visual_fixtures.dart';

void main() {
  test('empty input is explicit and partial input remains labeled', () {
    final spec = visual(
      type: 'scatter',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'x', columnId: 'x'),
        VisualBinding(role: 'y', columnId: 'y'),
      ],
    );
    final columns = <QueryColumn>[
      column('x', 'decimal'),
      column('y', 'decimal'),
    ];
    final empty = AdvancedVisualFixtureProjector.prepare(
      spec,
      batch(columns, const <List<TypedValue>>[]),
    );
    final emptyData = (empty as EngineSuccess<VisualData>).value;
    final emptySeries =
        emptyData.fields['series']! as List<Map<String, Object?>>;
    expect(emptySeries.single['points'], isEmpty);
    expect(
      (emptyData.fields['warnings']! as List<String>).single,
      contains('No plottable rows'),
    );

    final partial = AdvancedVisualFixtureProjector.prepare(
      spec,
      batch(columns, const <List<TypedValue>>[
        <TypedValue>[DecimalValue('1'), DecimalValue('2')],
      ], partial: true),
    );
    final partialData = (partial as EngineSuccess<VisualData>).value;
    expect(partialData.fields['partial'], isTrue);
    expect(
      (partialData.fields['warnings']! as List<String>).single,
      contains('partial'),
    );
    expect(partialData.fields['state'], 'fixture');
  });

  test('rejects result batches above the 2000-point project bound', () {
    final spec = visual(
      type: 'scatter',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'x', columnId: 'x'),
        VisualBinding(role: 'y', columnId: 'y'),
      ],
    );
    final rows = List<List<TypedValue>>.generate(
      2001,
      (index) => <TypedValue>[IntegerValue(index), IntegerValue(index)],
    );
    final columns = <QueryColumn>[
      column('x', 'integer'),
      column('y', 'integer'),
    ];
    final withinLimit = AdvancedVisualFixtureProjector.prepare(
      spec,
      batch(columns, rows.take(2000).toList(growable: false)),
    );
    expect(withinLimit, isA<EngineSuccess<VisualData>>());

    final result = AdvancedVisualFixtureProjector.prepare(
      spec,
      batch(columns, rows),
    );
    final overflow = result as EngineFailed<VisualData>;
    expect(overflow.failure.code, 'rowBudgetExceeded');
  });

  test('bounds per-row omission warnings and preserves a summary', () {
    final spec = visual(
      type: 'scatter',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'x', columnId: 'x'),
        VisualBinding(role: 'y', columnId: 'y'),
      ],
    );
    final rows = List<List<TypedValue>>.generate(
      40,
      (_) => const <TypedValue>[NullValue(), NullValue()],
    );
    final result = AdvancedVisualFixtureProjector.prepare(
      spec,
      batch(<QueryColumn>[
        column('x', 'decimal'),
        column('y', 'decimal'),
      ], rows),
    );
    final data = (result as EngineSuccess<VisualData>).value;
    final warnings = data.fields['warnings']! as List<String>;

    expect(warnings, hasLength(32));
    expect(warnings.last, contains('additional visual warnings were omitted'));
  });

  test('production advanced projections distinguish empty from incomplete', () {
    final spec = visual(
      type: 'scatter',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'x', columnId: 'x'),
        VisualBinding(role: 'y', columnId: 'y'),
      ],
    );
    final columns = <QueryColumn>[
      column('x', 'decimal'),
      column('y', 'decimal'),
    ];
    const omittedCoordinates = <List<TypedValue>>[
      <TypedValue>[NullValue(), NullValue()],
    ];

    final complete = AdvancedVisualProjector.prepareAuthorizedBatch(
      spec,
      batch(columns, omittedCoordinates),
    ) as EngineSuccess<VisualData>;
    final completePoints =
        (complete.value.fields['series']! as List<Map<String, Object?>>)
                .single['points']!
            as List<Map<String, Object?>>;
    expect(complete.value.fields['state'], 'empty');
    expect(completePoints, isEmpty);
    expect(
      (complete.value.fields['warnings']! as List<String>),
      contains(contains('Null scatter coordinate')),
    );

    final partial = AdvancedVisualProjector.prepareAuthorizedBatch(
      spec,
      batch(columns, omittedCoordinates, partial: true),
    ) as EngineSuccess<VisualData>;
    expect(partial.value.fields['state'], 'partial');
    expect(partial.value.fields['warnings'], contains(contains('incomplete')));

    final continued = AdvancedVisualProjector.prepareAuthorizedBatch(
      spec,
      batch(columns, omittedCoordinates, continuation: 'next'),
    ) as EngineSuccess<VisualData>;
    expect(continued.value.fields['state'], 'partial');
    expect(
      continued.value.fields['warnings'],
      contains(contains('incomplete')),
    );
  });

  test('zero funnel and treemap totals produce explicit empty projections', () {
    final funnel = visual(
      type: 'funnel',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'stage', columnId: 'stage'),
        VisualBinding(role: 'value', columnId: 'value'),
      ],
      style: const <String, Object?>{
        'stageOrder': <String>['Lead', 'Won'],
      },
    );
    final funnelResult = AdvancedVisualProjector.prepareAuthorizedBatch(
      funnel,
      batch(
        <QueryColumn>[column('stage', 'text'), column('value', 'integer')],
        const <List<TypedValue>>[
          <TypedValue>[TextValue('Lead'), IntegerValue(0)],
          <TypedValue>[TextValue('Won'), IntegerValue(0)],
        ],
      ),
    ) as EngineSuccess<VisualData>;
    expect(funnelResult.value.fields['state'], 'empty');
    expect(funnelResult.value.fields['warnings'], contains(contains('zero')));

    final treemap = visual(
      type: 'treemap',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'label', columnId: 'label'),
        VisualBinding(role: 'weight', columnId: 'weight'),
      ],
    );
    final treemapResult = AdvancedVisualProjector.prepareAuthorizedBatch(
      treemap,
      batch(
        <QueryColumn>[column('label', 'text'), column('weight', 'integer')],
        const <List<TypedValue>>[
          <TypedValue>[TextValue('A'), IntegerValue(0)],
        ],
      ),
    ) as EngineSuccess<VisualData>;
    expect(treemapResult.value.fields['state'], 'empty');
    expect(treemapResult.value.fields['warnings'], contains(contains('zero')));
  });
}
