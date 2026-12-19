import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_app/features/visuals/advanced/advanced_visual_tooltip_text.dart';
import 'package:test/test.dart';

void main() {
  test('formats typed nulls and bounds long text tooltip values', () {
    expect(formatAdvancedTooltipTypedValue(const NullValue()), '(blank)');

    final text = List<String>.filled(200, 'x').join();
    final formatted = formatAdvancedTooltipTypedValue(TextValue(text));

    expect(formatted.length, advancedTooltipTextLimit);
    expect(formatted.endsWith('...'), isTrue);
    expect(
      formatAdvancedTooltipScalar(double.infinity),
      isEmpty,
    );
  });
}
