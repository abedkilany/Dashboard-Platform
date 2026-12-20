import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:material_ui/material_ui.dart';

/// Edits the current persisted visual's type and mappings. Available columns
/// come only from the current spec's existing bindings; a host must supply the
/// authorized result resolver before a saved edit can be rendered.
final class VisualSpecEditor extends StatefulWidget {
  const VisualSpecEditor({
    required this.visualId,
    required this.availableColumnIds,
    this.spec,
    super.key,
  });

  final VisualId visualId;
  final VisualSpec? spec;
  final List<ColumnId> availableColumnIds;

  static VisualStyle? buildChartStyle(
    String type,
    List<VisualBinding> bindings,
  ) => _buildChartStyle(type, bindings);

  static VisualStyle? buildConditionalStyle({
    required ColumnId columnId,
    required String threshold,
    required String fillColor,
  }) {
    if (columnId.isEmpty ||
        !RegExp(r'^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(threshold) ||
        !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(fillColor)) {
      return null;
    }
    return VisualStyle(
      schemaVersion: 1,
      fields: <String, Object?>{
        'match': 'first',
        'rules': <Object?>[
          <String, Object?>{
            'id': 'visual_editor_threshold',
            'columnId': columnId,
            'priority': 0,
            'operator': 'greaterOrEqual',
            'threshold': <String, Object?>{
              'type': 'decimal',
              'value': threshold,
            },
            'style': <String, Object?>{'fillColor': fillColor},
          },
        ],
      },
    );
  }

  static String? bindingError(String type, List<VisualBinding> bindings) {
    final roles = bindings.map((binding) => binding.role).toSet();
    if (type == 'card' || type == 'kpi') {
      final allowed = type == 'card'
          ? const <String>{'value'}
          : const <String>{'value', 'comparison', 'status'};
      if (!roles.contains('value') ||
          roles.any((role) => !allowed.contains(role))) {
        return 'Cards need a value field; KPI fields may also include comparison and status.';
      }
    }
    final definition = AdvancedVisualRegistry.definitions[type];
    if (definition != null && type != 'custom_declarative') {
      final allowed = definition.roles.map((role) => role.name).toSet();
      if (type == 'decomposition_tree') {
        allowed.addAll(
          List<String>.generate(8, (index) => 'dimension_${index + 1}'),
        );
      }
      if (roles.any((role) => !allowed.contains(role)) ||
          definition.roles.any(
            (role) => role.required && !roles.contains(role.name),
          )) {
        return 'Choose the required roles for this visual type.';
      }
    }
    return null;
  }

  @override
  State<VisualSpecEditor> createState() => _VisualSpecEditorState();
}

VisualStyle? _buildChartStyle(String type, List<VisualBinding> bindings) {
  if (!const <String>{
    'column',
    'bar',
    'line',
    'area',
    'pie',
    'donut',
    'combo',
    'gauge',
  }.contains(type)) {
    return null;
  }
  final values = bindings
      .where((binding) => binding.role.startsWith('value:'))
      .toList(growable: false);
  final categories = bindings.where((binding) => binding.role == 'category');
  final gauge = type == 'gauge';
  final minValues = type == 'combo' ? 2 : 1;
  if (bindings.length != values.length + (gauge ? 0 : 1) ||
      values.length < minValues ||
      values.length > 8 ||
      (gauge
          ? categories.isNotEmpty || values.length != 1
          : categories.length != 1)) {
    return null;
  }
  final series = <Map<String, Object?>>[];
  for (final binding in values) {
    final id = binding.role.substring('value:'.length);
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) return null;
    series.add(<String, Object?>{
      'id': id,
      'label': id,
      'renderKind': type == 'combo' ? 'line' : null,
      'axis': 'primary',
    });
  }
  return VisualStyle(
    schemaVersion: 1,
    fields: <String, Object?>{
      'chartSpecVersion': 1,
      'series': series,
      'primaryRange': null,
      'secondaryRange': null,
      'gaugeMinimum': gauge ? 0 : null,
      'gaugeMaximum': gauge ? 100 : null,
      'gaugeTarget': null,
      'pointBudget': 2000,
    },
  );
}

final class _VisualSpecEditorState extends State<VisualSpecEditor> {
  static const _types = <String>[
    'table',
    'matrix',
    'card',
    'kpi',
    'column',
    'bar',
    'line',
    'area',
    'pie',
    'donut',
    'combo',
    'gauge',
    'waterfall',
    'funnel',
    'scatter',
    'treemap',
    'map',
    'decomposition_tree',
    'custom_declarative',
  ];

  late String _type;
  late List<VisualBinding> _bindings;
  late List<String> _availableColumnIds;
  bool _conditionalEnabled = false;
  String? _conditionalColumnId;
  String _conditionalThreshold = '0';
  String _conditionalFill = '#FFF3CD';
  String? _error;

  @override
  void initState() {
    super.initState();
    _type = widget.spec?.type ?? 'table';
    _availableColumnIds = widget.availableColumnIds.toSet().toList();
    for (final binding in widget.spec?.bindings ?? const <VisualBinding>[]) {
      if (!_availableColumnIds.contains(binding.columnId)) {
        _availableColumnIds.add(binding.columnId);
      }
    }
    _bindings = List<VisualBinding>.of(
      widget.spec?.bindings ?? const <VisualBinding>[],
    );
    if (_bindings.isEmpty && _availableColumnIds.isNotEmpty) {
      _bindings.add(
        VisualBinding(role: 'field:1', columnId: _availableColumnIds.first),
      );
    }
    _conditionalColumnId = _bindings.isEmpty ? null : _bindings.first.columnId;
    final rules = widget.spec?.style.fields['rules'];
    if (rules is List && rules.isNotEmpty && rules.first is Map) {
      final columnId = (rules.first as Map)['columnId'];
      if (columnId is String && _availableColumnIds.contains(columnId)) {
        _conditionalColumnId = columnId;
        _conditionalEnabled = true;
      }
    }
  }

  List<String> get _columns => List<String>.unmodifiable(_availableColumnIds);

  void _setBinding(int index, VisualBinding binding) {
    setState(() {
      _bindings[index] = binding;
      _error = null;
    });
  }

  VisualSpec? _buildSpec() {
    if (_bindings.isEmpty ||
        _bindings.length > 256 ||
        _bindings.any(
          (binding) =>
              binding.role.trim().isEmpty ||
              binding.columnId.trim().isEmpty ||
              binding.role.length > 128,
        ) ||
        _bindings.map((binding) => binding.role).toSet().length !=
            _bindings.length) {
      setState(() => _error = 'Use unique, non-empty field roles.');
      return null;
    }
    final chartStyle = VisualSpecEditor.buildChartStyle(_type, _bindings);
    if (_isChart(_type) && chartStyle == null) {
      setState(() {
        _error = _type == 'combo'
            ? 'Combo charts need two to eight value fields.'
            : 'Charts need value fields and a category field.';
      });
      return null;
    }
    final bindingError = VisualSpecEditor.bindingError(_type, _bindings);
    if (bindingError != null) {
      setState(() => _error = bindingError);
      return null;
    }
    if (_type == 'custom_declarative' &&
        widget.spec?.style.fields['customVisual'] == null) {
      setState(
        () =>
            _error = 'Custom visuals need a validated declarative definition.',
      );
      return null;
    }
    if (_conditionalEnabled &&
        const <String>{'table', 'matrix'}.contains(_type) &&
        (_bindings.isEmpty ||
            !RegExp(r'^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$')
                .hasMatch(_conditionalThreshold) ||
            !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(_conditionalFill))) {
      setState(() => _error = 'Enter a valid decimal and #RRGGBB fill color.');
      return null;
    }
    return VisualSpec(
      id: widget.visualId,
      type: _type,
      bindings: _bindings,
      format:
          widget.spec?.format ?? FormatSpec(schemaVersion: 1, fields: const {}),
      style: chartStyle ?? _nonChartStyle(),
      interaction: _isChart(_type)
          ? VisualInteraction(
              schemaVersion: 1,
              fields: const {'selectionEnabled': true},
            )
          : widget.spec?.interaction ??
                VisualInteraction(schemaVersion: 1, fields: const {}),
      revision: (widget.spec?.revision ?? 0) + 1,
    );
  }

  VisualStyle _nonChartStyle() {
    final existing = widget.spec?.style;
    if (!_conditionalEnabled ||
        !const <String>{'table', 'matrix'}.contains(_type)) {
      return existing ?? VisualStyle(schemaVersion: 1, fields: const {});
    }
    return VisualSpecEditor.buildConditionalStyle(
          columnId: _conditionalColumnId ?? _bindings.first.columnId,
          threshold: _conditionalThreshold,
          fillColor: _conditionalFill,
        ) ??
        existing ??
        VisualStyle(schemaVersion: 1, fields: const {});
  }

  static bool _isChart(String type) => const <String>{
    'column',
    'bar',
    'line',
    'area',
    'pie',
    'donut',
    'combo',
    'gauge',
  }.contains(type);

  void _save() {
    final spec = _buildSpec();
    if (spec != null) Navigator.of(context).pop(spec);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit visual'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            DropdownButtonFormField<String>(
              initialValue: _types.contains(_type) ? _type : null,
              decoration: const InputDecoration(labelText: 'Visual type'),
              items: _types
                  .map(
                    (type) => DropdownMenuItem<String>(
                      value: type,
                      child: Text(type.replaceAll('_', ' ')),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (value) => setState(() {
                _type = value ?? _type;
                _error = null;
              }),
            ),
            const SizedBox(height: 12),
            Text(
              'Field bindings',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (var index = 0; index < _bindings.length; index++) ...<Widget>[
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextFormField(
                      key: ValueKey('role-$index-${_bindings[index].role}'),
                      initialValue: _bindings[index].role,
                      decoration: const InputDecoration(labelText: 'Role'),
                      onChanged: (role) => _setBinding(
                        index,
                        VisualBinding(
                          role: role,
                          columnId: _bindings[index].columnId,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: ValueKey(
                        'column-$index-${_bindings[index].columnId}',
                      ),
                      initialValue: _columns.contains(_bindings[index].columnId)
                          ? _bindings[index].columnId
                          : null,
                      decoration: const InputDecoration(labelText: 'Column'),
                      items: _columns
                          .map(
                            (columnId) => DropdownMenuItem<String>(
                              value: columnId,
                              child: Text(
                                columnId,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (columnId) {
                        if (columnId != null) {
                          _setBinding(
                            index,
                            VisualBinding(
                              role: _bindings[index].role,
                              columnId: columnId,
                            ),
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
            ],
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed:
                    _availableColumnIds.isEmpty || _bindings.length >= 256
                    ? null
                    : () => setState(() {
                        _bindings.add(
                          VisualBinding(
                            role: 'field:${_bindings.length + 1}',
                            columnId: _availableColumnIds.first,
                          ),
                        );
                        _error = null;
                      }),
                icon: const Icon(Icons.add),
                label: const Text('Add field'),
              ),
            ),
            if (const <String>{'table', 'matrix'}.contains(_type)) ...<Widget>[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _conditionalEnabled,
                title: const Text('Highlight values above a threshold'),
                onChanged: (enabled) => setState(() {
                  _conditionalEnabled = enabled ?? false;
                  _error = null;
                }),
              ),
              if (_conditionalEnabled)
                Column(
                  children: <Widget>[
                    DropdownButtonFormField<String>(
                      initialValue: _columns.contains(_conditionalColumnId)
                          ? _conditionalColumnId
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Rule column',
                      ),
                      items: _columns
                          .map(
                            (id) => DropdownMenuItem<String>(
                              value: id,
                              child: Text(id, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (value) =>
                          setState(() => _conditionalColumnId = value),
                    ),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextFormField(
                            initialValue: _conditionalThreshold,
                            decoration: const InputDecoration(
                              labelText: 'Decimal threshold',
                            ),
                            onChanged: (value) => _conditionalThreshold = value,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            initialValue: _conditionalFill,
                            decoration: const InputDecoration(
                              labelText: 'Fill color',
                            ),
                            onChanged: (value) => _conditionalFill = value,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
            ],
            if (_error case final error?) ...<Widget>[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save visual')),
    ],
  );
}
