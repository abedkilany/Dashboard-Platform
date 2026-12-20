import 'dart:async';

import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../features/visuals/advanced/advanced_visual_view.dart';
import '../features/visuals/charts/chart_visual.dart';
import '../features/visuals/registry/registered_authorized_visual_view.dart';
import '../features/visuals/tabular/conditional_cell_style_resolver.dart';
import '../features/visuals/tabular/registered_metric_visual.dart';
import '../features/visuals/tabular/visual_matrix_table.dart';
import '../features/visuals/tabular/visual_table.dart';
import 'sql_server_w02_composition.dart';

typedef DashboardVisualInput = ({
  VisualSpec spec,
  List<QueryResultRef> results,
});
typedef LoadDashboardVisual = Future<DashboardVisualInput?> Function(
  SqlServerW02Runtime runtime,
  SessionRef session,
  SourceGenerationStamp generation,
  OperationContext context,
);

/// Loads a host-selected visual through its current project spec and D03 refs.
final class DashboardVisualPage extends StatefulWidget {
  const DashboardVisualPage({
    required this.runtime,
    required this.operation,
    required this.load,
    super.key,
  });

  final SqlServerW02Runtime runtime;
  final OperationContext operation;
  final Future<DashboardVisualInput?> Function() load;

  @override
  State<DashboardVisualPage> createState() => _DashboardVisualPageState();
}

final class _DashboardVisualPageState extends State<DashboardVisualPage> {
  ({VisualSpec spec, RegisteredVisualRef ref})? _visual;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    final operation = widget.operation;
    final registry = widget.runtime.visuals;
    try {
      final input = await widget.load();
      if (!mounted || input == null || !_supports(input.spec.type)) return;
      operation.checkActive();
      final refs = input.results.take(257).toList(growable: false);
      if (refs.isEmpty || refs.length > 256) return;
      final issued = await registry.prepareRegistered(
        input.spec,
        Stream.fromIterable(refs),
        operation,
      );
      if (issued is! EngineSuccess<RegisteredVisualRef>) return;
      if (!mounted ||
          operation.cancellation.isCancelled ||
          operation.isExpired) {
        await registry.releaseVisual(issued.value, operation);
        return;
      }
      _visual = (spec: input.spec, ref: issued.value);
    } on Object {
      // A failed controller read never switches to a fixture or cached payload.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static const _charts = {
    'column',
    'bar',
    'line',
    'area',
    'pie',
    'donut',
    'combo',
    'gauge',
  };
  static const _advanced = {
    'waterfall',
    'funnel',
    'scatter',
    'treemap',
    'map',
    'decomposition_tree',
    'custom_declarative',
  };
  static const _metrics = {'card', 'kpi'};

  bool _supports(String type) =>
      _charts.contains(type) ||
      _advanced.contains(type) ||
      _metrics.contains(type) ||
      type == 'table' ||
      type == 'matrix';

  @override
  void dispose() {
    final visual = _visual;
    if (visual == null) {
      widget.operation.cancellation.cancel();
    } else {
      unawaited(
        widget.runtime.visuals.releaseVisual(visual.ref, widget.operation),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Visual')),
    body: switch (_visual) {
      (spec: final spec, ref: final ref) => _renderer(spec, ref),
      null when _loading => const Center(child: CircularProgressIndicator()),
      null => const Center(child: Text('The current visual is unavailable.')),
    },
  );

  Widget _renderer(VisualSpec spec, RegisteredVisualRef ref) {
    final runtime = widget.runtime;
    if (spec.type == 'table' || spec.type == 'matrix') {
      return _tabular(spec, ref);
    }
    if (_metrics.contains(spec.type)) {
      return RegisteredMetricVisual(
        results: runtime.results,
        visuals: runtime.visuals,
        operationContext: widget.operation,
        reference: ref,
      );
    }
    if (_advanced.contains(spec.type)) {
      return RegisteredAdvancedVisualView(
        results: runtime.results,
        visuals: runtime.visuals,
        operationContext: widget.operation,
        reference: ref,
        spec: spec,
      );
    }
    return RegisteredAuthorizedVisualView(
      resultsPort: runtime.results,
      visualPort: runtime.visuals,
      context: widget.operation,
      visual: ref,
      builder: (_, lease, _) =>
          lease.visualId == spec.id && lease.visualRevision == spec.revision
          ? ChartVisual(spec: spec, data: lease.data)
          : const Center(child: Text('The current visual is unavailable.')),
    );
  }

  Widget _tabular(VisualSpec spec, RegisteredVisualRef ref) {
    final runtime = widget.runtime;
    final locale = LocaleTag(
      Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en-US',
    );
    String formatValue(Object value, FormatSpec format, LocaleTag _) =>
        const TypedValueFormatter().format(
          value as TypedValue,
          FormatConfiguration.fromSpec(format),
        );
    if (spec.type == 'matrix') {
      return RegisteredVisualMatrix(
        results: runtime.results,
        visuals: runtime.visuals,
        operation: widget.operation,
        reference: ref,
        valueFormat: spec.format,
        locale: locale,
        formatValue: formatValue,
      );
    }
    try {
      return RegisteredVisualTable(
        results: runtime.results,
        visuals: runtime.visuals,
        operation: widget.operation,
        reference: ref,
        formats: {
          for (final binding in spec.bindings) binding.columnId: spec.format,
        },
        locale: locale,
        formatValue: formatValue,
        resolveConditionalStyle: spec.style.fields.containsKey('rules')
            ? compileConditionalCellStyles(spec.style)
            : (_, _) => null,
      );
    } on FormatException {
      return const Center(child: Text('The table format is unavailable.'));
    }
  }
}
