import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

import 'advanced_decomposition_tree.dart';
import 'advanced_visual_painter.dart';
import 'advanced_visual_tooltip.dart';

/// Feature-level renderer for D08 advanced VisualData.
///
/// Only a verified D03 handoff may produce ready/partial VisualData. W3 fixture
/// projections carry state=fixture and are deliberately not rendered as live.
final class AdvancedVisualView extends StatelessWidget {
  const AdvancedVisualView({
    super.key,
    required this.data,
    this.onFilterIntent,
  });

  final VisualData data;
  final ValueChanged<FilterIntent>? onFilterIntent;

  @override
  Widget build(BuildContext context) {
    final fields = data.fields;
    final state = fields['state'];
    final kind = fields['kind'];
    final rawCustomForPreview = fields['customVisual'];
    final fixtureCustomPreview =
        kind == 'custom_declarative' &&
        state == 'fixture' &&
        rawCustomForPreview is Map &&
        fields['sourceProvenance'] == 'unverified-query-batch';
    if (data.schemaVersion != 1 ||
        fields['chartSchema'] != 1 ||
        (state != 'ready' &&
            state != 'partial' &&
            state != 'empty' &&
            !fixtureCustomPreview)) {
      return const _StatusState(
        icon: Icons.lock_outline,
        message: 'Visual data is unverified or unsupported.',
      );
    }

    final rawSeries = fields['series'];
    if (kind is! String ||
        rawSeries is! List ||
        (rawSeries.isEmpty && kind != 'custom_declarative')) {
      return const _StatusState(
        icon: Icons.info_outline,
        message: 'No visual data is available.',
      );
    }
    final series = rawSeries.isEmpty
        ? <String, Object?>{
            'label': 'Custom visual',
            'points': const <Object?>[],
          }
        : rawSeries.first;
    if (series is! Map) {
      return const _StatusState(
        icon: Icons.error_outline,
        message: 'Visual data has an invalid series.',
      );
    }
    if (kind == 'decomposition_tree') {
      final visualId = series['id'];
      if (visualId is! String) {
        return const _StatusState(
          icon: Icons.error_outline,
          message: 'Decomposition visual identity is missing.',
        );
      }
      return AdvancedDecompositionTree(
        data: data,
        visualId: visualId,
        onFilterIntent: onFilterIntent,
      );
    }
    final rawPoints = series['points'];
    if (rawPoints is! List) {
      return const _StatusState(
        icon: Icons.error_outline,
        message: 'Visual data has invalid points.',
      );
    }
    final points = <Map<String, Object?>>[];
    for (final raw in rawPoints) {
      if (raw is Map && raw.keys.every((key) => key is String)) {
        points.add(<String, Object?>{
          for (final entry in raw.entries) entry.key as String: entry.value,
        });
      } else {
        return const _StatusState(
          icon: Icons.error_outline,
          message: 'Visual point contains invalid data.',
        );
      }
    }
    final rawCustom = fields['customVisual'];
    if (kind == 'custom_declarative' && rawCustom is! Map) {
      return const _StatusState(
        icon: Icons.error_outline,
        message: 'Custom visual specification is unavailable.',
      );
    }
    if (state == 'empty' || (points.isEmpty && kind != 'custom_declarative')) {
      return const _StatusState(
        icon: Icons.insert_chart_outlined,
        message: 'No rows matched this visual.',
      );
    }

    final theme = Theme.of(context);
    final customLabel =
        rawCustom is Map && rawCustom['accessibilityLabel'] is String
        ? rawCustom['accessibilityLabel'] as String
        : null;
    final seriesLabel =
        customLabel ??
        (series['label'] is String ? series['label'] as String : kind);
    final warning = fields['warnings'] is List
        ? (fields['warnings'] as List).whereType<String>().join(' ')
        : '';
    return Semantics(
      container: true,
      label: seriesLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (state == 'partial')
            const ListTile(
              leading: Icon(Icons.warning_amber_outlined),
              title: Text('Partial result'),
              dense: true,
            ),
          if (fixtureCustomPreview)
            const ListTile(
              leading: Icon(Icons.preview_outlined),
              title: Text('Fixture preview — not production'),
              dense: true,
            ),
          if (kind == 'map')
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Text('Coordinate grid; no region geometry or map tiles.'),
            ),
          SizedBox(
            height: 280,
            child: CustomPaint(
              painter: AdvancedVisualPainter(
                kind: kind,
                points: points,
                color: theme.colorScheme.primary,
                gridColor: theme.colorScheme.outlineVariant,
                customVisual: rawCustom is Map
                    ? <String, Object?>{
                        for (final entry in rawCustom.entries)
                          if (entry.key is String)
                            entry.key as String: entry.value,
                      }
                    : null,
                customColors: <String, Color>{
                  'theme:primary': theme.colorScheme.primary,
                  'theme:secondary': theme.colorScheme.secondary,
                  'theme:surface': theme.colorScheme.surface,
                  'theme:error': theme.colorScheme.error,
                  'theme:onSurface': theme.colorScheme.onSurface,
                },
              ),
              child: const SizedBox.expand(),
            ),
          ),
          if (warning.isNotEmpty)
            Semantics(
              liveRegion: true,
              child: Text(warning, style: theme.textTheme.bodySmall),
            ),
          const SizedBox(height: 8),
          ...points
              .take(20)
              .map((point) => AdvancedVisualTooltip(point: point)),
        ],
      ),
    );
  }
}

final class _StatusState extends StatelessWidget {
  const _StatusState({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon),
          const SizedBox(height: 8),
          Text(message),
        ],
      ),
    ),
  );
}
