import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

import '../interaction/decomposition_tree_intent.dart';
import 'advanced_visual_presentation_state.dart';

/// Accessible, expandable W3 decomposition tree. Its callback carries only the
/// projected column bindings and typed values for the selected node.
final class AdvancedDecompositionTree extends StatefulWidget {
  const AdvancedDecompositionTree({
    super.key,
    required this.data,
    required this.spec,
    this.onFilterIntent,
    this.onNodeSelected,
  });

  final VisualData data;
  final VisualSpec spec;
  final ValueChanged<FilterIntent>? onFilterIntent;
  final ValueChanged<String>? onNodeSelected;

  @override
  State<AdvancedDecompositionTree> createState() =>
      _AdvancedDecompositionTreeState();
}

final class _AdvancedDecompositionTreeState
    extends State<AdvancedDecompositionTree> {
  final Set<String> _expanded = <String>{};

  @override
  Widget build(BuildContext context) {
    final state = widget.data.fields['state'];
    if (widget.data.schemaVersion != 1 ||
        widget.data.fields['kind'] != 'decomposition_tree' ||
        (state != 'ready' && state != 'partial' && state != 'empty')) {
      return const _TreeStatus(
        'Decomposition result is unverified or unsupported.',
      );
    }
    final rawSeries = widget.data.fields['series'];
    if (rawSeries is! List || rawSeries.isEmpty || rawSeries.first is! Map) {
      return const _TreeStatus('No decomposition data is available.');
    }
    final rawPoints = (rawSeries.first as Map)['points'];
    if (rawPoints is! List)
      return const _TreeStatus('Invalid decomposition nodes.');
    final points = <Map<String, Object?>>[];
    for (final raw in rawPoints) {
      if (raw is! Map || !raw.keys.every((key) => key is String)) {
        return const _TreeStatus('Invalid decomposition node.');
      }
      points.add(<String, Object?>{
        for (final entry in raw.entries) entry.key as String: entry.value,
      });
    }
    final AdvancedVisualPresentationState presentation;
    try {
      presentation = AdvancedVisualPresentationState.decode(
        rawState: state,
        rawWarnings: widget.data.fields['warnings'],
        pointCount: points.length,
      );
    } on FormatException {
      return const _TreeStatus('Decomposition status or warnings are invalid.');
    }
    final emptyMessage = presentation.emptyMessage;
    if (emptyMessage != null) {
      return _TreeStatus(emptyMessage, warnings: presentation.warnings);
    }
    final visible = points
        .where((point) {
          final parent = point['parentKey'];
          return parent == null ||
              (parent is String && _expanded.contains(parent));
        })
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (presentation.isPartial)
          Semantics(
            liveRegion: true,
            label: 'Partial result. Some decomposition data is unavailable.',
            child: const ListTile(
              leading: Icon(Icons.warning_amber_outlined),
              title: Text('Partial result'),
              dense: true,
            ),
          ),
        if (presentation.warningSummary.isNotEmpty)
          Semantics(
            liveRegion: true,
            label: presentation.warningSummary,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Text(presentation.warningSummary),
            ),
          ),
        for (final point in visible)
          _nodeTile(context, point, points, isPartial: presentation.isPartial),
      ],
    );
  }

  Widget _nodeTile(
    BuildContext context,
    Map<String, Object?> point,
    List<Map<String, Object?>> all, {
    required bool isPartial,
  }) {
    final key = point['nodeKey'];
    final label = point['category'] is String
        ? point['category'] as String
        : 'Dimension';
    final depth = point['depth'] is int ? point['depth'] as int : 1;
    final hasChildren = all.any((child) => child['parentKey'] == key);
    final expanded = key is String && _expanded.contains(key);
    final value = point['displayValue'] is String
        ? point['displayValue'] as String
        : '';
    final shownValue = value.isEmpty
        ? ''
        : isPartial
        ? 'Partial aggregate: ' + value
        : value;
    final message = shownValue.isEmpty ? label : label + ': ' + shownValue;
    return Tooltip(
      message: message,
      child: Semantics(
        button: true,
        expanded: hasChildren ? expanded : null,
        label: 'Depth ' + depth.toString() + ', ' + message,
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsetsDirectional.only(
            start: 16.0 + (depth - 1) * 20.0,
            end: 16,
          ),
          leading: hasChildren
              ? Icon(expanded ? Icons.expand_more : Icons.chevron_right)
              : const Icon(Icons.circle, size: 8),
          title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Text(shownValue),
          onTap: () {
            if (key is String && hasChildren) {
              setState(() {
                if (expanded) {
                  _expanded.remove(key);
                } else {
                  _expanded.add(key);
                }
              });
            }
            final registered = widget.onNodeSelected;
            if (registered != null && key is String) {
              registered(key);
            } else {
              final intent = _filterIntent(point);
              if (intent != null) widget.onFilterIntent?.call(intent);
            }
          },
        ),
      ),
    );
  }

  FilterIntent? _filterIntent(Map<String, Object?> point) =>
      DecompositionTreeIntent.fromNode(spec: widget.spec, node: point);
}

final class _TreeStatus extends StatelessWidget {
  const _TreeStatus(this.message, {this.warnings = const <String>[]});
  final String message;
  final List<String> warnings;

  @override
  Widget build(BuildContext context) => Center(
    child: Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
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
