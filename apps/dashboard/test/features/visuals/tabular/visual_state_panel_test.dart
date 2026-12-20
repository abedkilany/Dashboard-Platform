import 'package:dashboard_app/features/visuals/tabular/visual_state_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test/test.dart';

void main() {
  group('visual state panel accessibility', () {
    test(
      'empty, partial and error states announce their explicit messages',
      () {
        for (final scenario in <(VisualLoadState, String)>[
          (VisualLoadState.empty, 'No matrix groups.'),
          (VisualLoadState.partial, 'Totals unavailable for partial results.'),
          (VisualLoadState.error, 'Matrix data is invalid.'),
        ]) {
          final panel = VisualStatePanel(
            state: scenario.$1,
            message: scenario.$2,
            child: const SizedBox.shrink(),
          );
          final built = panel.build(_BuildContext());
          final message = built is Column
              ? built.children.first as VisualStateMessage
              : built as VisualStateMessage;
          final semantics = message.build(_BuildContext()) as Semantics;

          expect(message.message, scenario.$2);
          expect(semantics.properties.label, scenario.$2);
          expect(semantics.properties.liveRegion, isTrue);
        }
      },
    );
  });
}

final class _BuildContext implements BuildContext {
  @override
  T? dependOnInheritedWidgetOfExactType<T extends InheritedWidget>({
    Object? aspect,
  }) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
