import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

import '../interaction/decomposition_tree_intent.dart';

/// Accessible, expandable W3 decomposition tree. Its callback carries only the
/// projected column bindings and typed values for the selected node.
final class AdvancedDecompositionTree extends StatefulWidget {
  const AdvancedDecompositionTree({
    super.key,
    required this.data,
    required this.visualId,
    this.onFilterIntent,
  });

  final VisualData data;
  final String visualId;
  final ValueChanged<FilterIntent>? onFilterIntent;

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
    if (state == 'empty' || points.isEmpty) {
      return const _TreeStatus('No rows matched this decomposition.');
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
        if (state == 'partial')
          const ListTile(
            leading: Icon(Icons.warning_amber_outlined),
            title: Text('Partial result'),
            dense: true,
          ),
        for (final point in visible) _nodeTile(context, point, points),
      ],
    );
  }

  Widget _nodeTile(
    BuildContext context,
    Map<String, Object?> point,
    List<Map<String, Object?>> all,
  ) {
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
    final message = value.isEmpty ? label : label + ': ' + value;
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
          trailing: Text(value),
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
            final intent = _filterIntent(point);
            if (intent != null) widget.onFilterIntent?.call(intent);
          },
        ),
      ),
    );
  }

  FilterIntent? _filterIntent(Map<String, Object?> point) =>
      DecompositionTreeIntent.fromNode(visualId: widget.visualId, node: point);
}

final class _TreeStatus extends StatelessWidget {
  const _TreeStatus(this.message);
  final String message;

  @override
  Widget build(BuildContext context) =>
      Center(child: Semantics(liveRegion: true, child: Text(message)));
}
