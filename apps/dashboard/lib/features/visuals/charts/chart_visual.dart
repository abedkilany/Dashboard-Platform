import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

import 'chart_painter.dart';
import 'chart_visual_model.dart';
import 'chart_visual_payload_parser.dart';

/// Accessible renderer for an already-prepared D08 chart result.
///
/// It accepts only the public D01 VisualSpec/VisualData envelope. It does not
/// query, format, aggregate, or expose fields outside the prepared payload.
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
      return Semantics(
        liveRegion: true,
        label: model.kind + ' chart has no data.',
        child: const Center(child: Text('No data')),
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
                  model.series[index].label,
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
              painter: ChartPainter(model, Directionality.of(context)),
              child: const SizedBox.expand(),
            ),
          ),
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
