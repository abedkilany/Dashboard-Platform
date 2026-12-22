import 'package:dashboard_app/features/visuals/advanced/advanced_visual_presentation_state.dart';
import 'package:test/test.dart';

void main() {
  group('advanced visual presentation state', () {
    test(
      'partial empty results stay incomplete and retain visible warnings',
      () {
        final state = AdvancedVisualPresentationState.decode(
          rawState: 'partial',
          rawWarnings: const <Object?>[
            'More pages may be available.',
            'Null coordinates were omitted.',
          ],
          pointCount: 0,
        );

        expect(state.isPartial, isTrue);
        expect(state.emptyMessage, contains('Partial result'));
        expect(state.emptyMessage, contains('No complete visual points'));
        expect(
          state.warningSummary,
          'More pages may be available. Null coordinates were omitted.',
        );
      },
    );

    test('complete zero-point results receive an explicit empty message', () {
      final state = AdvancedVisualPresentationState.decode(
        rawState: 'empty',
        rawWarnings: const <String>['The total is zero.'],
        pointCount: 0,
      );

      expect(state.isPartial, isFalse);
      expect(state.emptyMessage, contains('No plottable data'));
      expect(state.warningSummary, 'The total is zero.');
    });

    test('rejects malformed or unbounded warning envelopes', () {
      expect(
        () => AdvancedVisualPresentationState.decode(
          rawState: 'ready',
          rawWarnings: List<String>.filled(33, 'warning'),
          pointCount: 1,
        ),
        throwsFormatException,
      );
      expect(
        () => AdvancedVisualPresentationState.decode(
          rawState: 'ready',
          rawWarnings: const <Object?>[''],
          pointCount: 1,
        ),
        throwsFormatException,
      );
    });
  });
}
