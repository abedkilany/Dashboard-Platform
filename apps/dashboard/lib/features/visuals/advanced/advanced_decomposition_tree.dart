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
  final DecompositionTreeFilterState _filterState =
      DecompositionTreeFilterState();

  @override
  void didUpdateWidget(covariant AdvancedDecompositionTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data ||
        oldWidget.spec.id != widget.spec.id ||
        oldWidget.spec.revision != widget.spec.revision) {
      _filterState.clear();
      _expanded.clear();
    }
  }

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
    final selected = _filterState.selected;
    final scopedPoints = selected?.restrict(points) ?? points;
    final visible = scopedPoints
        .where((point) {
          if (selected != null && point['nodeKey'] == selected.nodeKey) {
            return true;
          }
          final parent = point['parentKey'];
          return (selected == null && parent == null) ||
              (selected != null && parent == selected.nodeKey) ||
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
        if (selected != null)
          Semantics(
            liveRegion: true,
            label: 'Selected decomposition context: ${selected.pathLabel}',
            child: ListTile(
              dense: true,
              title: Text('Context: ${selected.pathLabel}'),
              trailing: TextButton(
                onPressed: () => setState(_filterState.clear),
                child: const Text('Clear context'),
              ),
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
            final selected = _filterState.select(
              spec: widget.spec,
              point: point,
              points: all,
            );
            if (selected != null) {
              setState(() {});
              widget.onFilterIntent?.call(selected.intent);
            }
            final registered = widget.onNodeSelected;
            if (registered != null && key is String) registered(key);
          },
        ),
      ),
    );
  }
}

/// Small local interaction state used by the tree and its state tests.
final class DecompositionTreeFilterState {
  DecompositionTreeFilterContext? selected;

  DecompositionTreeFilterContext? select({
    required VisualSpec spec,
    required Map<String, Object?> point,
    required List<Map<String, Object?>> points,
  }) {
    final next = DecompositionTreeFilterContext.fromNode(
      spec: spec,
      point: point,
      points: points,
    );
    if (next != null) selected = next;
    return next;
  }

  void clear() => selected = null;

  List<Map<String, Object?>> restrict(List<Map<String, Object?>> points) =>
      selected?.restrict(points) ?? points;
}

/// Validated local filter state for the selected node and its descendants.
/// It only changes this tree's display; applying the intent to page filters is
/// still the responsibility of the caller's authorized filter boundary.
final class DecompositionTreeFilterContext {
  const DecompositionTreeFilterContext._({
    required this.intent,
    required this.nodeKey,
    required this.pathLabel,
  });

  final FilterIntent intent;
  final String nodeKey;
  final String pathLabel;

  static DecompositionTreeFilterContext? fromNode({
    required VisualSpec spec,
    required Map<String, Object?> point,
    required List<Map<String, Object?>> points,
  }) {
    final intent = DecompositionTreeIntent.fromNode(spec: spec, node: point);
    if (intent == null ||
        !VisualSelectionIntent.isValidResolvedIntent(
          intent,
          visualId: spec.id,
        )) {
      return null;
    }
    final key = point['nodeKey'];
    if (key is! String ||
        points.where((candidate) => candidate['nodeKey'] == key).length != 1) {
      return null;
    }
    final rawPath = point['path'];
    final path =
        rawPath is List &&
            rawPath.isNotEmpty &&
            rawPath.length <= 8 &&
            rawPath.every((part) => part is String && part.length <= 256)
        ? rawPath.cast<String>().join(' › ')
        : (point['category'] is String ? point['category'] as String : 'node');
    return DecompositionTreeFilterContext._(
      intent: intent,
      nodeKey: key,
      pathLabel: path.length <= 2048 ? path : path.substring(0, 2048),
    );
  }

  List<Map<String, Object?>> restrict(List<Map<String, Object?>> points) {
    final byKey = <String, Map<String, Object?>>{};
    for (final point in points) {
      final key = point['nodeKey'];
      if (key is! String || byKey.containsKey(key)) return const [];
      byKey[key] = point;
    }
    if (!byKey.containsKey(nodeKey)) return const [];
    return points.where((point) => _isInSubtree(point, byKey)).toList();
  }

  bool _isInSubtree(
    Map<String, Object?> point,
    Map<String, Map<String, Object?>> byKey,
  ) {
    var current = point;
    for (var depth = 0; depth <= byKey.length; depth++) {
      if (current['nodeKey'] == nodeKey) return true;
      final parent = current['parentKey'];
      if (parent is! String) return false;
      final next = byKey[parent];
      if (next == null) return false;
      current = next;
    }
    return false;
  }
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
