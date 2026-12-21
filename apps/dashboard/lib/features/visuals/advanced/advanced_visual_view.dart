import 'dart:convert';

import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../registry/authorized_visual_view.dart';
import '../registry/registered_authorized_visual_view.dart';
import 'advanced_decomposition_tree.dart';
import 'advanced_visual_painter.dart';
import 'advanced_visual_presentation_state.dart';
import 'advanced_visual_tooltip.dart';
import 'offline_region_map_painter.dart';

/// Advanced visual renderer. The shared view gate revalidates D03 references
/// before paint and blanks the visual on revocation or expiry.
final class AdvancedVisualView extends StatelessWidget {
  const AdvancedVisualView({
    super.key,
    required this.resultsPort,
    required this.operationContext,
    required this.spec,
    required this.authorizedData,
    this.isLoading = false,
    this.hasError = false,
    this.onFilterIntent,
  });

  final AuthorizedQueryResultsPort resultsPort;
  final OperationContext operationContext;
  final VisualSpec spec;
  final AuthorizedVisualData? authorizedData;
  final bool isLoading;
  final bool hasError;
  final ValueChanged<FilterIntent>? onFilterIntent;

  @override
  Widget build(BuildContext context) => AuthorizedVisualView(
    resultsPort: resultsPort,
    context: operationContext,
    data: authorizedData,
    isLoading: isLoading,
    hasError: hasError,
    builder: (context, data) => _AdvancedVisualContent(
      data: data,
      spec: spec,
      onFilterIntent: onFilterIntent,
    ),
  );
}

/// R2 variant, with registered selection handles and current result leases.
final class RegisteredAdvancedVisualView extends StatelessWidget {
  const RegisteredAdvancedVisualView({
    super.key,
    required this.results,
    required this.visuals,
    required this.operationContext,
    required this.reference,
    required this.spec,
    this.onFilterIntent,
  });

  final ErrorAwareQueryResultsPort results;
  final RegisteredVisualizationPort visuals;
  final OperationContext operationContext;
  final RegisteredVisualRef reference;
  final VisualSpec spec;
  final ValueChanged<FilterIntent>? onFilterIntent;

  @override
  Widget build(BuildContext context) => RegisteredAuthorizedVisualView(
    resultsPort: results,
    visualPort: visuals,
    context: operationContext,
    visual: reference,
    onFilterIntent: onFilterIntent,
    builder: (context, lease, select) {
      if (lease.visualId != spec.id || lease.visualRevision != spec.revision) {
        return const _StatusState(
          icon: Icons.lock_outline,
          message: 'Authorized visual specification changed.',
        );
      }
      final selections = {
        for (final selection in lease.selections)
          selection.elementKey: selection.ref,
      };
      return _AdvancedVisualContent(
        data: lease.data,
        spec: spec,
        onFilterIntent: onFilterIntent,
        selectNode: (nodeKey) {
          final selection = selections[jsonEncode(['node', nodeKey])];
          if (selection != null) select(selection);
        },
      );
    },
  );
}

/// Stateless paint layer. It is private so callers cannot bypass the D03 gate.
final class _AdvancedVisualContent extends StatelessWidget {
  const _AdvancedVisualContent({
    required this.data,
    required this.spec,
    this.onFilterIntent,
    this.selectNode,
  });

  final VisualData data;
  final VisualSpec spec;
  final ValueChanged<FilterIntent>? onFilterIntent;
  final ValueChanged<String>? selectNode;

  @override
  Widget build(BuildContext context) {
    final fields = data.fields;
    final state = fields['state'];
    final kind = fields['kind'];
    if (data.schemaVersion != 1 ||
        fields['chartSchema'] != 1 ||
        (state != 'ready' && state != 'partial' && state != 'empty')) {
      return const _StatusState(
        icon: Icons.lock_outline,
        message: 'Visual data is unverified or unsupported.',
      );
    }

    final rawSeries = fields['series'];
    if (kind is! String ||
        kind != spec.type ||
        rawSeries is! List ||
        (rawSeries.isEmpty && kind != 'custom_declarative')) {
      return const _StatusState(
        icon: Icons.info_outline,
        message: 'No visual data is available.',
      );
    }
    final series = rawSeries.isEmpty
        ? <String, Object?>{
            'id': spec.id,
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
    if (series['id'] != spec.id) {
      return const _StatusState(
        icon: Icons.error_outline,
        message: 'Visual identity does not match its authorized specification.',
      );
    }
    if (kind == 'decomposition_tree') {
      return AdvancedDecompositionTree(
        data: data,
        spec: spec,
        onFilterIntent: onFilterIntent,
        onNodeSelected: selectNode,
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
    final AdvancedVisualPresentationState presentation;
    try {
      presentation = AdvancedVisualPresentationState.decode(
        rawState: state,
        rawWarnings: fields['warnings'],
        pointCount: points.length,
      );
    } on FormatException {
      return const _StatusState(
        icon: Icons.error_outline,
        message: 'Visual status or warnings are invalid.',
      );
    }
    final emptyMessage = presentation.emptyMessage;
    if (kind != 'custom_declarative' && emptyMessage != null) {
      return _StatusState(
        icon: Icons.insert_chart_outlined,
        message: emptyMessage,
        warnings: presentation.warnings,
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
    final accessibleLabel = kind == 'custom_declarative'
        ? seriesLabel
        : '$seriesLabel, ${points.length} data points, ${presentation.state}.';
    final warning = presentation.warningSummary;
    final regions = kind == 'map'
        ? points.map((point) => point['region']).whereType<String>().toSet()
        : const <String>{};
    return Semantics(
      container: true,
      label: accessibleLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (presentation.isPartial)
            Semantics(
              liveRegion: true,
              label: 'Partial result. Some visual data is unavailable.',
              child: const ListTile(
                leading: Icon(Icons.warning_amber_outlined),
                title: Text('Partial result'),
                dense: true,
              ),
            ),
          if (kind == 'map')
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                regions.isEmpty
                    ? 'Coordinate grid'
                    : OfflineRegionGeometry.attribution,
              ),
            ),
          SizedBox(
            height: 280,
            child: CustomPaint(
              painter: regions.isNotEmpty
                  ? OfflineRegionMapPainter(
                      regions: regions,
                      fill: theme.colorScheme.primary,
                      outline: theme.colorScheme.outline,
                    )
                  : AdvancedVisualPainter(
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
          if (points.length > 20)
            ExpansionTile(
              title: Text('${points.length - 20} more data points'),
              children: <Widget>[
                SizedBox(
                  height: 240,
                  child: ListView.builder(
                    itemCount: points.length - 20,
                    itemBuilder: (context, index) =>
                        AdvancedVisualTooltip(point: points[index + 20]),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

final class _StatusState extends StatelessWidget {
  const _StatusState({
    required this.icon,
    required this.message,
    this.warnings = const <String>[],
  });

  final IconData icon;
  final String message;
  final List<String> warnings;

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
          for (final warning in warnings)
            Semantics(
              liveRegion: true,
              label: warning,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(warning),
              ),
            ),
        ],
      ),
    ),
  );
}
