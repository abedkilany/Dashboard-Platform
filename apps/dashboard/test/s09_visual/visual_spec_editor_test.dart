import 'package:dashboard_app/features/visuals/charts/chart_visual_model.dart';
import 'package:dashboard_app/features/visuals/visual_spec_editor.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('visual editor chart bindings', () {
    test('builds a bounded chart style from explicit category/value roles', () {
      final style = VisualSpecEditor.buildChartStyle('line', const [
        VisualBinding(role: 'category', columnId: 'month'),
        VisualBinding(role: 'value:revenue', columnId: 'amount'),
      ]);

      expect(style, isNotNull);
      expect(style!.fields['chartSpecVersion'], 1);
      expect(style.fields['pointBudget'], 2000);
      expect(style.fields['series'], [
        {
          'id': 'revenue',
          'label': 'revenue',
          'renderKind': null,
          'axis': 'primary',
        },
      ]);
    });

    test('requires two explicit series for combo charts', () {
      expect(
        VisualSpecEditor.buildChartStyle('combo', const [
          VisualBinding(role: 'category', columnId: 'month'),
          VisualBinding(role: 'value:revenue', columnId: 'amount'),
        ]),
        isNull,
      );
      expect(
        VisualSpecEditor.buildChartStyle('combo', const [
          VisualBinding(role: 'category', columnId: 'month'),
          VisualBinding(role: 'value:revenue', columnId: 'amount'),
          VisualBinding(role: 'value:cost', columnId: 'cost'),
        ]),
        isNotNull,
      );
    });

    test('gauge mappings omit category and retain one value series', () {
      expect(
        VisualSpecEditor.buildChartStyle('gauge', const [
          VisualBinding(role: 'value:completion', columnId: 'completion'),
        ])!.fields['gaugeMinimum'],
        0,
      );
      expect(
        VisualSpecEditor.buildChartStyle('gauge', const [
          VisualBinding(role: 'category', columnId: 'month'),
          VisualBinding(role: 'value:completion', columnId: 'completion'),
        ]),
        isNull,
      );
    });

    test('card and advanced types reject incomplete bindings before save', () {
      expect(
        VisualSpecEditor.bindingError('card', const [
          VisualBinding(role: 'field', columnId: 'value'),
        ]),
        isNotNull,
      );
      expect(
        VisualSpecEditor.bindingError('scatter', const [
          VisualBinding(role: 'x', columnId: 'x'),
        ]),
        isNotNull,
      );
      expect(
        VisualSpecEditor.bindingError('scatter', const [
          VisualBinding(role: 'x', columnId: 'x'),
          VisualBinding(role: 'y', columnId: 'y'),
        ]),
        isNull,
      );
    });
  });

  test('conditional formatting writes a typed first-match rule', () {
    final style = VisualSpecEditor.buildConditionalStyle(
      columnId: 'amount',
      threshold: '125.50',
      fillColor: '#FFF3CD',
    );
    final rules = style!.fields['rules'] as List<Object?>;

    expect(style.fields['match'], 'first');
    expect((rules.single as Map)['columnId'], 'amount');
    expect(
      VisualSpecEditor.buildConditionalStyle(
        columnId: 'amount',
        threshold: 'NaN',
        fillColor: 'red',
      ),
      isNull,
    );
  });

  test('conditional formatting writes a typed first-match rule', () {
    final style = VisualSpecEditor.buildConditionalStyle(
      columnId: 'amount',
      threshold: '125.50',
      fillColor: '#FFF3CD',
    );
    final rules = style!.fields['rules'] as List<Object?>;

    expect(style.fields['match'], 'first');
    expect((rules.single as Map)['columnId'], 'amount');
    expect(
      VisualSpecEditor.buildConditionalStyle(
        columnId: 'amount',
        threshold: 'NaN',
        fillColor: 'red',
      ),
      isNull,
    );
  });

  test(
    'chart tooltips expose only bounded projected category and value text',
    () {
      final message = chartPointTooltipMessage(
        ChartVisualSeries(
          id: 'series',
          label: 'Revenue',
          renderKind: 'line',
          axis: 'primary',
          points: const <ChartVisualPoint>[
            ChartVisualPoint(
              category: 'January',
              value: 12,
              displayValue: '\$12',
              sourceRow: 0,
            ),
          ],
        ),
        const ChartVisualPoint(
          category: 'January',
          value: 12,
          displayValue: '\$12',
          sourceRow: 0,
        ),
      );

      expect(message, 'Revenue, January: \$12');
      expect(message.contains('sourceRow'), isFalse);
    },
  );
}
