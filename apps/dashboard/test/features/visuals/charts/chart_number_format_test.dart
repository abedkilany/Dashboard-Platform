import 'package:dashboard_app/features/visuals/charts/chart_number_format.dart';
import 'package:test/test.dart';

void main() {
  group('formatChartAxisNumber', () {
    test('uses decimal and grouping marks for English', () {
      expect(formatChartAxisNumber(12.3456, 'en'), '12.35');
      expect(formatChartAxisNumber(1234.56, 'en'), '1,235');
    });

    test('uses decimal and grouping marks for French and German', () {
      expect(formatChartAxisNumber(12.3456, 'fr'), '12,35');
      expect(formatChartAxisNumber(1234.56, 'de'), '1.235');
    });

    test('keeps very large finite ticks bounded with an exponent', () {
      expect(formatChartAxisNumber(1.234e100, 'en'), '1.234e+100');
    });
  });
}
