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

    expect(data.fields.keys.toSet(), <String>{
      'chartSchema',
      'kind',
      'state',
      'series',
      'options',
      'warnings',
    });
    expect(data.schemaVersion, 1);
  });

  test(
    'accessible chart summary names visible points and the bounded remainder',
    () {
      final points = <Object?>[
        for (var index = 0; index < 21; index++)
          fixtures.chartVisualPoint(
            category: 'C$index',
            sourceRow: index,
            value: index.toDouble(),
            displayValue: index.toString(),
          ),
      ];
      final model = parseChartVisualData(
        fixtures.chartVisualSpec(),
        fixtures.chartVisualData(
          series: <Object?>[
            fixtures.chartVisualSeries(
              id: 'value',
              renderKind: 'line',
              points: points,
            ),
          ],
        ),
      );

      expect(model.accessibleSummary, contains('value: C0: 0'));
      expect(model.accessibleSummary, contains('C19: 19'));
      expect(model.accessibleSummary, contains('1 additional points'));
    },
  );

  test('gauge accessibility summary exposes min, max and target', () {
    final model = parseChartVisualData(
      fixtures.chartVisualSpec(type: 'gauge'),
      fixtures.chartVisualData(
        kind: 'gauge',
        series: <Object?>[
          fixtures.chartVisualSeries(
            id: 'value',
            renderKind: 'gauge',
            points: <Object?>[
              fixtures.chartVisualPoint(
                category: 'Today',
                sourceRow: 0,
                value: 72.5,
                displayValue: '72.5',
              ),
            ],
          ),
        ],
        options: const <String, Object?>{
          'primaryRange': null,
          'secondaryRange': null,
          'gaugeMinimum': 0.0,
          'gaugeMaximum': 100.0,
          'gaugeTarget': 75.0,
        },
      ),
    );

    expect(model.accessibleSummary, contains('Minimum 0'));
    expect(model.accessibleSummary, contains('Maximum 100'));
    expect(model.accessibleSummary, contains('Target 75'));
  });
}
