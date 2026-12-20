import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../registry/registered_authorized_visual_view.dart';
import 'visual_metric_cards.dart';
import 'visual_state_panel.dart';

final class RegisteredMetricVisual extends StatelessWidget {
  const RegisteredMetricVisual({
    super.key,
    required this.results,
    required this.visuals,
    required this.operationContext,
    required this.reference,
  });

  final ErrorAwareQueryResultsPort results;
  final RegisteredVisualizationPort visuals;
  final OperationContext operationContext;
  final RegisteredVisualRef reference;

  @override
  Widget build(BuildContext context) => RegisteredAuthorizedVisualView(
    resultsPort: results,
    visualPort: visuals,
    context: operationContext,
    visual: reference,
    builder: (context, lease, _) {
      final data = lease.data.fields;
      final kind = data['kind'];
      if (lease.data.schemaVersion != 1 ||
          (kind != 'card' && kind != 'kpi') ||
          data['chartSchema'] != 1 ||
          data['title'] is! String ||
          data['format'] is! Map<String, Object?>) {
        return const VisualStateMessage(
          icon: Icons.error_outline,
          message: 'Unable to display this visual',
        );
      }
      final state = switch (data['state']) {
        'ready' => VisualLoadState.ready,
        'empty' => VisualLoadState.empty,
        'partial' => VisualLoadState.partial,
        _ => VisualLoadState.error,
      };
      final format = FormatSpec(
        schemaVersion: 1,
        fields: data['format']! as Map<String, Object?>,
      );
      final locale =
          Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en-US';
      String formatValue(Object value, FormatSpec format, LocaleTag _) =>
          const TypedValueFormatter().format(
            value as TypedValue,
            FormatConfiguration.fromSpec(format),
          );
      final title = data['title']! as String;
      final value = data['value'] as TypedValue?;
      if (kind == 'kpi') {
        return KpiVisualCard(
          title: title,
          state: state,
          value: value,
          format: format,
          comparison: data['comparison'] as TypedValue?,
          statusLabel: data['status'] as String?,
          locale: LocaleTag(locale),
          formatValue: formatValue,
        );
      }
      return NumericVisualCard(
        title: title,
        state: state,
        format: format,
        value: value,
        unit: data['unit'] as String?,
        locale: LocaleTag(locale),
        formatValue: formatValue,
      );
    },
  );
}
