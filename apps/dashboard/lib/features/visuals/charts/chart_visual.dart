import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

import 'chart_painter.dart';
import 'chart_visual_model.dart';
import 'chart_visual_payload_parser.dart';

/// Accessible low-level renderer for an already-prepared D08 chart result.
///
/// It accepts only the public D01 VisualSpec/VisualData envelope. It does not
/// query, format, aggregate, or expose fields outside the prepared payload.
/// Compose live results through `AuthorizedChartVisual`; a VisualData payload
/// alone cannot establish current authorization.
final class ChartVisual extends StatelessWidget {
  const ChartVisual({
    required this.spec,
    this.data,
    this.isLoading = false,
    this.hasError = false,
    super.key,
  });

  final VisualSpec spec;
  final VisualData? data;
  final bool isLoading;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return Semantics(
        liveRegion: true,
        label: 'Loading chart data.',
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (hasError || data == null) {
      return Semantics(
        liveRegion: true,
        label: 'Chart data is unavailable.',
        child: const Center(child: Text('Chart unavailable')),
      );
    }
    final ChartVisualModel model;
    try {
      model = parseChartVisualData(spec, data!);
    } on FormatException {
      return Semantics(
        liveRegion: true,
        label: 'Chart data is invalid or unsupported.',
        child: const Center(child: Text('Chart unavailable')),
      );
    }

    if (model.state == 'empty') {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          for (final warning in model.warnings)
            Semantics(
              liveRegion: true,
              label: warning,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Text(warning),
              ),
            ),
          Semantics(
            liveRegion: true,
            label: model.kind + ' chart has no data.',
            child: const Text('No data'),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (model.state == 'partial')
          Semantics(
            liveRegion: true,
            label: 'Partial data. Some results are unavailable.',
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Text('Partial data'),
            ),
          ),
        if (model.state == 'partial' &&
            !model.series.any(
              (series) => series.points.any((point) => point.value != null),
            ))
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('No complete chart points are available yet.'),
          ),
        for (final warning in model.warnings)
          Semantics(
            liveRegion: true,
            label: warning,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Text(warning),
            ),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: <Widget>[
            if (model.kind == 'pie' || model.kind == 'donut')
              for (
                var index = 0;
                index < model.series.single.points.length && index < 12;
                index++
              )
                _legendItem(
                  ChartPalette.colorAt(index),
                  model.series.single.points[index].category +
                      ': ' +
                      (model.series.single.points[index].displayValue ??
                          'blank'),
                )
            else
              for (var index = 0; index < model.series.length; index++)
                _legendItem(
                  ChartPalette.colorAt(index),
                  model.kind == 'combo'
                      ? '${model.series[index].label} '
                            '(${model.series[index].axis} scale)'
                      : model.series[index].label,
                ),
            if ((model.kind == 'pie' || model.kind == 'donut') &&
                model.series.single.points.length > 12)
              Text(
                (model.series.single.points.length - 12).toString() +
                    ' more categories',
              ),
          ],
        ),
        Expanded(
          child: Semantics(
            container: true,
            label: model.accessibleSummary,
            child: CustomPaint(
              painter: ChartPainter(
                model,
                Directionality.of(context),
                Localizations.localeOf(context),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        ExpansionTile(
          title: const Text('Data point details'),
          children: <Widget>[
            for (final entry in <(ChartVisualSeries, ChartVisualPoint)>[
              for (final series in model.series)
                for (final point in series.points) (series, point),
            ].take(100))
              Tooltip(
                message: chartPointTooltipMessage(entry.$1, entry.$2),
                child: ListTile(
                  dense: true,
                  title: Text(
                    entry.$2.category,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${entry.$1.label}: ${entry.$2.displayValue ?? 'blank'}',
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _legendItem(Color color, String label) => Semantics(
    label: label,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          width: 10,
          height: 10,
          child: DecoratedBox(
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ),
        const SizedBox(width: 4),
        Text(label),
      ],
    ),
  );
}
