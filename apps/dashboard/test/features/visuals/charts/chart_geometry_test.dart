import 'package:dashboard_app/features/visuals/charts/chart_geometry.dart';
import 'package:test/test.dart';

void main() {
  group('chart geometry', () {
    test('normalizes opposite finite extremes without overflow', () {
      expect(
        chartUnitFraction(0, minimum: -1e308, maximum: 1e308),
        0.5,
      );
      expect(
        chartUnitFraction(1e308, minimum: -1e308, maximum: 1e308),
        1.0,
      );
      expect(
        interpolateChartNumber(-1e308, 1e308, 0.5),
        0,
      );
    });

    test('retains bounded coordinates for negative-only ranges', () {
      expect(chartUnitFraction(-5, minimum: -10, maximum: 0), 0.5);
    });

    test('uses a centered fraction for a degenerate numeric range', () {
      expect(chartUnitFraction(5, minimum: 5, maximum: 5), 0.5);
    });
  });
}
