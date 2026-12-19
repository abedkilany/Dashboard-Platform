import 'package:dashboard_app/features/visuals/advanced/advanced_visual_geometry.dart';
import 'package:test/test.dart';

void main() {
  group('advanced visual geometry', () {
    test('normalizes opposite finite extremes without overflow', () {
      expect(
        advancedVisualUnitFraction(0, minimum: -1e308, maximum: 1e308),
        0.5,
      );
      expect(
        advancedVisualUnitFraction(
          1e308,
          minimum: -1e308,
          maximum: 1e308,
        ),
        1,
      );
      expect(
        advancedVisualUnitFraction(
          -1e308,
          minimum: -1e308,
          maximum: 1e308,
        ),
        0,
      );
    });

    test('centers equal bounds and clamps coordinates to the plot', () {
      expect(advancedVisualUnitFraction(7, minimum: 7, maximum: 7), 0.5);
      expect(advancedVisualUnitFraction(12, minimum: 0, maximum: 10), 1);
      expect(advancedVisualUnitFraction(-2, minimum: 0, maximum: 10), 0);
    });

    test('uses a finite neutral coordinate for invalid geometry input', () {
      expect(
        advancedVisualUnitFraction(double.infinity, minimum: 0, maximum: 1),
        0.5,
      );
      expect(
        advancedVisualUnitFraction(0, minimum: double.nan, maximum: 1),
        0.5,
      );
    });
  });
}
