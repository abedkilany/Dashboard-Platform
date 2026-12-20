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
import '../features/visuals/visual_spec_editor.dart';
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
    required this.newOperation,
    required this.load,
    this.visualId,
    this.availableColumnIds = const <ColumnId>[],
    super.key,
  });

  final SqlServerW02Runtime runtime;
  final OperationContext operation;
  final OperationContext Function() newOperation;
  final VisualId? visualId;
  final List<ColumnId> availableColumnIds;
  final Future<DashboardVisualInput?> Function(OperationContext) load;

  @override
  State<DashboardVisualPage> createState() => _DashboardVisualPageState();
}

final class _DashboardVisualPageState extends State<DashboardVisualPage> {
  ({VisualSpec spec, RegisteredVisualRef ref})? _visual;
  late OperationContext _currentOperation;
  bool _loading = true;
  String? _status;

  @override
  void initState() {
    super.initState();
    _currentOperation = widget.operation;
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    final registry = widget.runtime.visuals;
    try {
      final operation = widget.newOperation();
      _currentOperation = operation;
      final input = await widget.load(operation);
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
      _status = null;
    } on Object {
      // A failed controller read never switches to a fixture or cached payload.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editVisual() async {
    final visualId = widget.visualId ?? _visual?.spec.id;
    if (visualId == null || visualId.isEmpty) return;
    try {
      final editOperation = widget.newOperation();
      final existing = await widget.runtime.visualSpecs.resolve(
        visualId,
        editOperation,
      );
      if (!mounted) return;
      final draft = await showDialog<VisualSpec>(
        context: context,
        builder: (_) => VisualSpecEditor(
          visualId: visualId,
          spec: existing,
          availableColumnIds: widget.availableColumnIds,
        ),
      );
      if (!mounted || draft == null) return;
      final previous = _visual;
      final previousOperation = _currentOperation;
      setState(() {
        _loading = true;
      });
      final saveOperation = widget.newOperation();
      await widget.runtime.visualSpecs.save(
        spec: draft,
        expectedRevision: existing?.revision,
        context: saveOperation,
      );
      if (!mounted) return;
      if (previous != null) {
        setState(() => _visual = null);
        try {
          await widget.runtime.visuals.releaseVisual(
            previous.ref,
            previousOperation,
          );
        } on Object {
          // A stale handle must not block resolving the newly saved spec.
        }
      }
      await _prepare();
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _status = error.toString().contains('revisionConflict')
              ? 'Another visual edit was saved first. Reopen the editor and apply your changes again.'
              : 'The visual could not be saved. Resolve the current edit and try again.';
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_status!)));
      }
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
      _currentOperation.cancellation.cancel();
    } else {
      unawaited(
        widget.runtime.visuals.releaseVisual(visual.ref, _currentOperation),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Visual'),
      actions: [
        if (widget.visualId != null || _visual != null)
          IconButton(
            tooltip: 'Edit visual',
            onPressed: _loading ? null : _editVisual,
            icon: const Icon(Icons.edit_outlined),
          ),
      ],
    ),
    body: switch (_visual) {
      (spec: final spec, ref: final ref) => _renderer(spec, ref),
      null when _loading => const Center(child: CircularProgressIndicator()),
      null => Center(
        child: Text(_status ?? 'The current visual is unavailable.'),
      ),
    },
  );

  Widget _renderer(VisualSpec spec, RegisteredVisualRef ref) {
    final runtime = widget.runtime;
    final operation = _currentOperation;
    if (spec.type == 'table' || spec.type == 'matrix') {
      return _tabular(spec, ref);
    }
    if (_metrics.contains(spec.type)) {
      return RegisteredMetricVisual(
        results: runtime.results,
        visuals: runtime.visuals,
        operationContext: operation,
        reference: ref,
      );
    }
    if (_advanced.contains(spec.type)) {
      return RegisteredAdvancedVisualView(
        results: runtime.results,
        visuals: runtime.visuals,
        operationContext: operation,
        reference: ref,
        spec: spec,
      );
    }
    return RegisteredAuthorizedVisualView(
      resultsPort: runtime.results,
      visualPort: runtime.visuals,
      context: operation,
      visual: ref,
      builder: (_, lease, _) =>
          lease.visualId == spec.id && lease.visualRevision == spec.revision
          ? ChartVisual(spec: spec, data: lease.data)
          : const Center(child: Text('The current visual is unavailable.')),
    );
  }

  Widget _tabular(VisualSpec spec, RegisteredVisualRef ref) {
    final runtime = widget.runtime;
    final operation = _currentOperation;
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
        operation: operation,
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
        operation: operation,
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
