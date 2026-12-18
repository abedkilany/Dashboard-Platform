import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/tabular/tabular_visual_projectors.dart';
import 'package:test/test.dart';

VisualSpec _spec(
  String type,
  List<VisualBinding> bindings, {
  Map<String, Object?> style = const <String, Object?>{},
  Map<String, Object?> format = const <String, Object?>{},
}) =>
    VisualSpec(
      id: 'visual',
      type: type,
      bindings: bindings,
      format: FormatSpec(
        schemaVersion: 1,
        fields: <String, Object?>{'kind': 'number', ...format},
      ),
      style: VisualStyle(schemaVersion: 1, fields: style),
      interaction: VisualInteraction(
        schemaVersion: 1,
        fields: const <String, Object?>{},
      ),
      revision: 1,
    );

void main() {
  test('table projector emits only bound renderer data', () {
    final batch = QueryBatch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'shown', name: 'Shown', logicalType: 'text'),
        QueryColumn(id: 'hidden', name: 'Hidden', logicalType: 'text'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('visible'), TextValue('secret')],
      ],
      partial: false,
    );
    final result = TabularVisualProjectors.table(
      _spec('table', const <VisualBinding>[
        VisualBinding(role: 'value', columnId: 'shown'),
      ]),
      batch,
    );

    expect(result, isA<EngineSuccess<VisualData>>());
    final visual = (result as EngineSuccess<VisualData>).value;
    expect(visual.fields['kind'], 'table');
    expect(visual.fields['state'], 'ready');
    expect(
      (visual.fields['columns'] as List<QueryColumn>)
          .map((column) => column.id),
      <String>['shown'],
    );
    expect(visual.fields['rows'], <List<TypedValue>>[
      const <TypedValue>[TextValue('visible')],
    ]);
  });

  test('matrix projector requires exact roles and complete data', () {
    final spec = _spec(
      'matrix',
      const <VisualBinding>[
        VisualBinding(role: 'row', columnId: 'region'),
        VisualBinding(role: 'column', columnId: 'period'),
        VisualBinding(role: 'value', columnId: 'amount'),
      ],
      style: const <String, Object?>{'aggregation': 'sum'},
    );
    final batch = QueryBatch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'region', name: 'Region', logicalType: 'text'),
        QueryColumn(id: 'period', name: 'Period', logicalType: 'text'),
        QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('North'), TextValue('Q1'), DecimalValue('2.5')],
      ],
      partial: false,
    );
    final result = TabularVisualProjectors.matrix(spec, batch);
    expect(result, isA<EngineSuccess<VisualData>>());
    final visual = (result as EngineSuccess<VisualData>).value;
    expect(visual.fields['kind'], 'matrix');
    expect(visual.fields['complete'], isTrue);
    expect(visual.fields['grandTotal'], const DecimalValue('2.5'));

    final incomplete = QueryBatch(
      columns: batch.columns,
      rows: batch.rows,
      partial: true,
    );
    expect(
      TabularVisualProjectors.matrix(spec, incomplete),
      isA<EngineFailed<VisualData>>(),
    );
  });
}
