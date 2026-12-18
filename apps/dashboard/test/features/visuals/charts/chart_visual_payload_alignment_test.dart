import 'package:dashboard_app/features/visuals/charts/chart_visual_payload_parser.dart';
import 'package:test/test.dart';

import 'chart_visual_test_fixtures.dart' as fixtures;

void main() {
  group('chart row and kind validation', () {
    test('rejects duplicate source rows and stale cross-series alignment', () {
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(
            series: <Object?>[
              fixtures.chartVisualSeries(
                id: 'value',
                renderKind: 'line',
                points: <Object?>[
                  fixtures.chartVisualPoint(category: 'A', sourceRow: 0),
                  fixtures.chartVisualPoint(category: 'B', sourceRow: 0),
                ],
              ),
            ],
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(type: 'combo'),
          fixtures.chartVisualData(
            kind: 'combo',
            series: <Object?>[
              fixtures.chartVisualSeries(
                id: 'left',
                renderKind: 'column',
                points: <Object?>[
                  fixtures.chartVisualPoint(category: 'A', sourceRow: 0),
                ],
              ),
              fixtures.chartVisualSeries(
                id: 'right',
                renderKind: 'line',
                points: <Object?>[
                  fixtures.chartVisualPoint(category: 'A', sourceRow: 1),
                ],
              ),
            ],
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects pie negatives and invalid gauge ranges', () {
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(type: 'pie'),
          fixtures.chartVisualData(
            kind: 'pie',
            series: <Object?>[
              fixtures.chartVisualSeries(
                id: 'value',
                renderKind: 'pie',
                points: <Object?>[
                  fixtures.chartVisualPoint(
                    category: 'A',
                    sourceRow: 0,
                    value: -1.0,
                    displayValue: '-1',
                  ),
                ],
              ),
            ],
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(type: 'gauge'),
          fixtures.chartVisualData(
            kind: 'gauge',
            series: <Object?>[
              fixtures.chartVisualSeries(
                id: 'value',
                renderKind: 'gauge',
                points: <Object?>[
                  fixtures.chartVisualPoint(
                    category: 'Value',
                    sourceRow: 0,
                  ),
                ],
              ),
            ],
            options: <String, Object?>{
              'primaryRange': null,
              'secondaryRange': null,
              'gaugeMinimum': 10.0,
              'gaugeMaximum': 10.0,
              'gaugeTarget': null,
            },
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
