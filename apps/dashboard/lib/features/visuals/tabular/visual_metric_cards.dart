import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

import 'visual_state_panel.dart';

typedef VisualValueFormatter = String Function(
  Object value,
  FormatSpec format,
  LocaleTag locale,
);

final class KpiVisualCard extends StatelessWidget {
  const KpiVisualCard({
    required this.title,
    required this.state,
    required this.format,
    required this.locale,
    required this.formatValue,
    this.value,
    this.comparison,
    this.comparisonFormat,
    this.statusLabel,
    this.message,
    super.key,
  });

  final String title;
  final VisualLoadState state;
  final TypedValue? value;
  final FormatSpec format;
  final FormatSpec? comparisonFormat;
  final LocaleTag locale;
  final VisualValueFormatter formatValue;
  final TypedValue? comparison;
  final String? statusLabel;
  final String? message;

  @override
  Widget build(BuildContext context) => _MetricCard(
    title: title,
    state: state,
    value: value,
    format: format,
    locale: locale,
    formatValue: formatValue,
    comparison: comparison,
    comparisonFormat: comparisonFormat ?? format,
    statusLabel: statusLabel,
    message: message,
    emptyLabel: 'No value',
  );
}

final class NumericVisualCard extends StatelessWidget {
  const NumericVisualCard({
    required this.title,
    required this.state,
    required this.format,
    required this.locale,
    required this.formatValue,
    this.value,
    this.unit,
    this.message,
    super.key,
  });

  final String title;
  final VisualLoadState state;
  final TypedValue? value;
  final String? unit;
  final FormatSpec format;
  final LocaleTag locale;
  final VisualValueFormatter formatValue;
  final String? message;

  @override
  Widget build(BuildContext context) => _MetricCard(
    title: title,
    state: state,
    value: value,
    format: format,
    locale: locale,
    formatValue: formatValue,
    unit: unit,
    message: message,
    emptyLabel: 'No value',
  );
}

final class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.state,
    required this.value,
    required this.format,
    required this.locale,
    required this.formatValue,
    required this.emptyLabel,
    this.comparison,
    this.comparisonFormat,
    this.statusLabel,
    this.unit,
    this.message,
  });

  final String title;
  final VisualLoadState state;
  final TypedValue? value;
  final FormatSpec format;
  final LocaleTag locale;
  final VisualValueFormatter formatValue;
  final String emptyLabel;
  final TypedValue? comparison;
  final FormatSpec? comparisonFormat;
  final String? statusLabel;
  final String? unit;
  final String? message;

  @override
  Widget build(BuildContext context) {
    if (state == VisualLoadState.loading ||
        state == VisualLoadState.empty ||
        state == VisualLoadState.denied ||
        state == VisualLoadState.error) {
      return Card(
        child: Semantics(
          label: title,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 12),
                VisualStatePanel(
                  state: state,
                  message: message,
                  child: const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      );
    }

    late final String display;
    late final String? comparisonText;
    try {
      display = value == null
          ? emptyLabel
          : formatValue(value!, format, locale);
      comparisonText = comparison == null
          ? null
          : formatValue(comparison!, comparisonFormat ?? format, locale);
    } on Exception {
      return Card(
        child: Semantics(
          label: '$title. Unable to display this visual.',
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 12),
                const VisualStatePanel(
                  state: VisualLoadState.error,
                  message: 'Value format is invalid.',
                  child: SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final visibleValue = unit == null || unit!.isEmpty
        ? display
        : '$display $unit';
    final parts = <String>[
      title,
      visibleValue,
      if (comparisonText != null) 'Comparison $comparisonText',
      if (statusLabel != null) statusLabel!,
      if (state == VisualLoadState.stale) message ?? 'Showing stale data',
      if (state == VisualLoadState.partial) message ?? 'Showing partial data',
    ];
    return Semantics(
      container: true,
      label: parts.join('. '),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 12),
              Text(
                visibleValue,
                style: Theme.of(context).textTheme.headlineMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (comparisonText != null) ...<Widget>[
                const SizedBox(height: 4),
                Text('Comparison: $comparisonText'),
              ],
              if (statusLabel != null) ...<Widget>[
                const SizedBox(height: 4),
                Text(statusLabel!),
              ],
              if (state == VisualLoadState.stale) ...<Widget>[
                const SizedBox(height: 8),
                VisualStateMessage(
                  icon: Icons.schedule,
                  message: message ?? 'Showing stale data',
                ),
              ],
              if (state == VisualLoadState.partial) ...<Widget>[
                const SizedBox(height: 8),
                VisualStateMessage(
                  icon: Icons.warning_amber_outlined,
                  message: message ?? 'Showing partial data',
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
