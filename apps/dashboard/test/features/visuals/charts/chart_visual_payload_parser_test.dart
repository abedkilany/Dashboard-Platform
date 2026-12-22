import 'package:dashboard_app/features/visuals/charts/chart_visual_payload_parser.dart';
import 'package:test/test.dart';

import 'chart_visual_test_fixtures.dart' as fixtures;

void main() {
  group('parseChartVisualData', () {
    test('keeps an empty partial page explicitly incomplete', () {
      final result = parseChartVisualData(
        fixtures.chartVisualSpec(),
        fixtures.chartVisualData(
          state: 'partial',
          series: <Object?>[
            fixtures.chartVisualSeries(
              id: 'value',
              renderKind: 'line',
              points: const <Object?>[],
            ),
          ],
          warnings: const <Object?>['More data may be available.'],
        ),
      );

      expect(result.state, 'partial');
      expect(result.series.single.points, isEmpty);
      expect(result.warnings, contains('More data may be available.'));
    });

    test('rejects unknown envelope, series, option and point keys', () {
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(
            extra: const <String, Object?>{'unexpected': true},
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(
            series: <Object?>[
              <String, Object?>{
                ...fixtures.chartVisualSeries(
                  id: 'value',
                  renderKind: 'line',
                  points: <Object?>[
                    fixtures.chartVisualPoint(category: 'A', sourceRow: 0),
                  ],
                ),
                'executable': true,
              },
            ],
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(
            options: <String, Object?>{
              'primaryRange': null,
              'secondaryRange': null,
              'gaugeMinimum': null,
              'gaugeMaximum': null,
              'gaugeTarget': null,
              'sampling': 'implicit',
            },
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(
            series: <Object?>[
              fixtures.chartVisualSeries(
                id: 'value',
                renderKind: 'line',
                points: <Object?>[
                  <String, Object?>{
                    ...fixtures.chartVisualPoint(category: 'A', sourceRow: 0),
                    'tooltip': 'unbound',
                  },
                ],
              ),
            ],
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects invalid type and unknown or falsely ready states', () {
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(type: 'pie'),
          fixtures.chartVisualData(),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(state: 'complete'),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(
            series: <Object?>[
              fixtures.chartVisualSeries(
                id: 'value',
                renderKind: 'line',
                points: const <Object?>[],
              ),
            ],
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects axis and gauge options unused by the chart kind', () {
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(
            options: <String, Object?>{
              'primaryRange': null,
              'secondaryRange': <String, Object?>{
                'minimum': 0.0,
                'maximum': 10.0,
              },
              'gaugeMinimum': null,
              'gaugeMaximum': null,
              'gaugeTarget': null,
            },
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseChartVisualData(
          fixtures.chartVisualSpec(),
          fixtures.chartVisualData(
            options: <String, Object?>{
              'primaryRange': null,
              'secondaryRange': null,
              'gaugeMinimum': 0.0,
              'gaugeMaximum': null,
              'gaugeTarget': null,
            },
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
