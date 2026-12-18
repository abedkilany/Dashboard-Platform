import 'package:dashboard_app/features/visuals/charts/chart_visual_payload_parser.dart';
import 'package:test/test.dart';

import 'chart_visual_test_fixtures.dart' as fixtures;

void main() {
  test('partial empty chart keeps incompleteness and warning accessible', () {
    final model = parseChartVisualData(
      fixtures.chartVisualSpec(),
      fixtures.chartVisualData(
        state: 'partial',
        series: <Object?>[
          fixtures.chartVisualSeries(
            id: 'value',
            renderKind: 'line',
            points: <Object?>[
              fixtures.chartVisualPoint(
                category: 'A',
                sourceRow: 0,
                value: null,
                displayValue: null,
              ),
            ],
          ),
        ],
        warnings: const <Object?>['More results may be available.'],
      ),
    );

    expect(model.state, 'partial');
    expect(model.accessibleSummary, contains('partial'));
    expect(model.accessibleSummary, contains('More results may be available.'));
    expect(model.accessibleSummary, contains('blank'));
  });

  test('chart output remains the frozen V1 shape without selection fields', () {
    final data = fixtures.chartVisualData();

    expect(
      data.fields.keys.toSet(),
      <String>{'chartSchema', 'kind', 'state', 'series', 'options', 'warnings'},
    );
    expect(data.schemaVersion, 1);
  });
}
