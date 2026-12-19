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
      contains('No rows'),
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

  test('rejects result batches above the 1000-row project bound', () {
    final spec = visual(
      type: 'scatter',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'x', columnId: 'x'),
        VisualBinding(role: 'y', columnId: 'y'),
      ],
    );
    final rows = List<List<TypedValue>>.generate(
      1001,
      (index) => <TypedValue>[IntegerValue(index), IntegerValue(index)],
    );
    final result = AdvancedVisualFixtureProjector.prepare(
      spec,
      batch(<QueryColumn>[
        column('x', 'integer'),
        column('y', 'integer'),
      ], rows),
    );
    expect(result, isA<EngineFailed<VisualData>>());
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
      batch(<QueryColumn>[column('x', 'decimal'), column('y', 'decimal')], rows),
    );
    final data = (result as EngineSuccess<VisualData>).value;
    final warnings = data.fields['warnings']! as List<String>;

    expect(warnings, hasLength(32));
    expect(warnings.last, contains('additional visual warnings were omitted'));
  });
}
