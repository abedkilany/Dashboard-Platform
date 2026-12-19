import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/charts/chart_visual_projector.dart';
import 'package:test/test.dart';

const _seriesKeys = <String, Object?>{
  'id': 'sales',
  'label': 'Sales',
  'renderKind': null,
  'axis': 'primary',
};

VisualSpec _visual({
  String type = 'column',
  List<VisualBinding>? bindings,
  Map<String, Object?>? styleFields,
  Map<String, Object?> interactionFields = const <String, Object?>{
    'selectionEnabled': true,
  },
}) =>
    VisualSpec(
      id: 'visual-1',
      type: type,
      bindings: bindings ??
          const <VisualBinding>[
            VisualBinding(role: 'category', columnId: 'month'),
            VisualBinding(role: 'value:sales', columnId: 'amount'),
          ],
      format: FormatSpec(schemaVersion: 1, fields: const <String, Object?>{}),
      style: VisualStyle(
        schemaVersion: 1,
        fields: styleFields ?? <String, Object?>{
          'chartSpecVersion': 1,
          'series': <Object?>[_seriesKeys],
          'primaryRange': null,
          'secondaryRange': null,
          'gaugeMinimum': null,
          'gaugeMaximum': null,
          'gaugeTarget': null,
          'pointBudget': 200,
        },
      ),
      interaction: VisualInteraction(
        schemaVersion: 1,
        fields: interactionFields,
      ),
      revision: 1,
    );

QueryBatch _batch({
  List<List<TypedValue>>? rows,
  bool partial = false,
  String? continuation,
}) =>
    QueryBatch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'month', name: 'Month', logicalType: 'text'),
        QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
      ],
      rows: rows ?? <List<TypedValue>>[
        const <TypedValue>[TextValue('Jan'), DecimalValue('2.50')],
        const <TypedValue>[TextValue('Feb'), DecimalValue('4.00')],
      ],
      partial: partial,
      continuation: continuation,
    );

void main() {
  group('ChartVisualProjector persisted X04 grammar', () {
    test('maps exact ordered series and bindings to ChartSpec', () {
      final decoded = ChartVisualProjector.decode(_visual());

      expect(decoded.chartSpec.kind, ChartKind.column);
      expect(decoded.chartSpec.series.single.id, 'sales');
      expect(decoded.chartSpec.series.single.valueColumnId, 'amount');
      expect(decoded.chartSpec.categoryColumnId, 'month');
      expect(decoded.selectionEnabled, isTrue);
    });

    test('rejects unknown style keys and extra or missing binding roles', () {
      final fields = <String, Object?>{
        'chartSpecVersion': 1,
        'series': <Object?>[_seriesKeys],
        'primaryRange': null,
        'secondaryRange': null,
        'gaugeMinimum': null,
        'gaugeMaximum': null,
        'gaugeTarget': null,
        'pointBudget': 200,
        'expression': 'unsafe',
      };
      expect(
        () => ChartVisualProjector.decode(_visual(styleFields: fields)),
        throwsA(isA<ChartVisualSpecException>()),
      );
      expect(
        () => ChartVisualProjector.decode(
          _visual(
            bindings: const <VisualBinding>[
              VisualBinding(role: 'category', columnId: 'month'),
              VisualBinding(role: 'value:sales', columnId: 'amount'),
              VisualBinding(role: 'value:other', columnId: 'other'),
            ],
          ),
        ),
        throwsA(isA<ChartVisualSpecException>()),
      );
    });

    test('rejects unsupported versions and invalid combo ranges', () {
      final unsupported = <String, Object?>{
        'chartSpecVersion': 2,
        'series': <Object?>[_seriesKeys],
        'primaryRange': null,
        'secondaryRange': null,
        'gaugeMinimum': null,
        'gaugeMaximum': null,
        'gaugeTarget': null,
        'pointBudget': 200,
      };
      expect(
        () => ChartVisualProjector.decode(
          _visual(styleFields: unsupported),
        ),
        throwsA(isA<ChartVisualSpecException>()),
      );

      final validComboFields = <String, Object?>{
        'chartSpecVersion': 1,
        'series': <Object?>[
          <String, Object?>{
            'id': 'sales',
            'label': 'Sales',
            'renderKind': 'column',
            'axis': 'primary',
          },
          <String, Object?>{
            'id': 'units',
            'label': 'Units',
            'renderKind': 'line',
            'axis': 'secondary',
          },
        ],
        'primaryRange': null,
        'secondaryRange': <String, Object?>{
          'minimum': 0,
          'maximum': 100,
        },
        'gaugeMinimum': null,
        'gaugeMaximum': null,
        'gaugeTarget': null,
        'pointBudget': 200,
      };
      final validCombo = ChartVisualProjector.decode(
        _visual(
          type: 'combo',
          styleFields: validComboFields,
          bindings: const <VisualBinding>[
            VisualBinding(role: 'category', columnId: 'month'),
            VisualBinding(role: 'value:sales', columnId: 'amount'),
            VisualBinding(role: 'value:units', columnId: 'amount'),
          ],
        ),
      );
      expect(validCombo.chartSpec.series, hasLength(2));
      expect(validCombo.chartSpec.secondaryRange?.maximum, 100);

      final comboFields = <String, Object?>{
        'chartSpecVersion': 1,
        'series': <Object?>[
          _seriesKeys,
          <String, Object?>{
            'id': 'units',
            'label': 'Units',
            'renderKind': 'line',
            'axis': 'secondary',
          },
        ],
        'primaryRange': null,
        'secondaryRange': null,
        'gaugeMinimum': null,
        'gaugeMaximum': null,
        'gaugeTarget': null,
        'pointBudget': 200,
      };
      expect(
        () => ChartVisualProjector.decode(
          _visual(
            type: 'combo',
            styleFields: comboFields,
            bindings: const <VisualBinding>[
              VisualBinding(role: 'category', columnId: 'month'),
              VisualBinding(role: 'value:sales', columnId: 'amount'),
              VisualBinding(role: 'value:units', columnId: 'amount'),
            ],
          ),
        ),
        throwsA(isA<ChartVisualSpecException>()),
      );
    });

    test('produces canonical typed chart selection locators', () {
      final projection = ChartVisualProjector.prepare(_visual(), _batch());

      expect(projection.selections, hasLength(2));
      expect(projection.selections.first.elementKey, '["chart","sales",0]');
      expect(projection.selections.first.categoryColumnId, 'month');
      expect(projection.selections.first.value, const TextValue('Jan'));
      expect(projection.toVisualData().fields['chartSchema'], 1);
      expect(
        (projection.toVisualData().fields['series'] as List<Object?>).single,
        isA<Map<String, Object?>>(),
      );
    });

    test('gauge target is retained only inside its declared range', () {
      Map<String, Object?> gaugeStyle({required double target}) =>
          <String, Object?>{
            'chartSpecVersion': 1,
            'series': <Object?>[_seriesKeys],
            'primaryRange': null,
            'secondaryRange': null,
            'gaugeMinimum': 0.0,
            'gaugeMaximum': 100.0,
            'gaugeTarget': target,
            'pointBudget': 200,
          };
      final gauge = _visual(
        type: 'gauge',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'value:sales', columnId: 'amount'),
        ],
        styleFields: gaugeStyle(target: 80),
        interactionFields: const <String, Object?>{
          'selectionEnabled': false,
        },
      );
      final projection = ChartVisualProjector.prepare(
        gauge,
        _batch(
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('Today'), DecimalValue('72.5')],
          ],
        ),
      );
      final options = projection.toVisualData().fields['options']!
          as Map<String, Object?>;
      expect(projection.chart.spec.gaugeTarget, 80);
      expect(options['gaugeTarget'], 80);

      expect(
        () => ChartVisualProjector.decode(
          _visual(
            type: 'gauge',
            bindings: const <VisualBinding>[
              VisualBinding(role: 'value:sales', columnId: 'amount'),
            ],
            styleFields: gaugeStyle(target: 101),
            interactionFields: const <String, Object?>{
              'selectionEnabled': false,
            },
          ),
        ),
        throwsA(
          isA<ChartVisualSpecException>().having(
            (error) => error.code,
            'code',
            'invalidGaugeRange',
          ),
        ),
      );
    });

    test('omits selections when disabled and preserves incomplete result state', () {
      final visual = _visual(
        interactionFields: const <String, Object?>{'selectionEnabled': false},
      );
      final projection = ChartVisualProjector.prepare(
        visual,
        _batch(rows: const <List<TypedValue>>[], continuation: 'next'),
      );

      expect(projection.selections, isEmpty);
      expect(projection.toVisualData().fields['state'], 'partial');
      expect(projection.chart.warnings, isNotEmpty);
    });

    test('typed projector failures do not publish a ready payload', () {
      final result = ChartVisualProjector.project(
        _visual(
          styleFields: <String, Object?>{
            'chartSpecVersion': 1,
            'series': <Object?>[_seriesKeys],
            'primaryRange': null,
            'secondaryRange': null,
            'gaugeMinimum': null,
            'gaugeMaximum': null,
            'gaugeTarget': null,
            'pointBudget': 2,
          },
        ),
        _batch(
          rows: <List<TypedValue>>[
            const <TypedValue>[TextValue('Jan'), DecimalValue('1')],
            const <TypedValue>[TextValue('Feb'), DecimalValue('2')],
            const <TypedValue>[TextValue('Mar'), DecimalValue('3')],
          ],
        ),
      );

      expect(result, isA<EngineFailed<VisualData>>());
      expect((result as EngineFailed<VisualData>).failure.code, 'pointBudgetExceeded');
    });
  });
}
