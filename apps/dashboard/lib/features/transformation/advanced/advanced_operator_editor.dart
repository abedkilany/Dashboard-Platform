import 'package:material_ui/material_ui.dart';

import 'local_advanced_operator_draft.dart';

/// Feature-local editor for W2 advanced transformation options.
///
/// The callback receives presentation state only. This widget neither persists
/// a pipeline nor invokes an engine; those bindings wait for the approved
/// versioned operator argument contract.
final class AdvancedOperatorEditor extends StatefulWidget {
  const AdvancedOperatorEditor({
    super.key,
    required this.columns,
    required this.inputReferences,
    required this.onDraft,
  });

  final List<TransformationColumnChoice> columns;
  final List<String> inputReferences;
  final ValueChanged<LocalAdvancedOperatorDraft> onDraft;

  @override
  State<AdvancedOperatorEditor> createState() => _AdvancedOperatorEditorState();
}

final class _AdvancedOperatorEditorState extends State<AdvancedOperatorEditor> {
  final _formKey = GlobalKey<FormState>();
  final _delimiter = TextEditingController();
  final _outputName = TextEditingController();
  final _matchValue = TextEditingController();
  final _replacementValue = TextEditingController();
  final _limit = TextEditingController(text: '100');
  final Set<String> _selectedColumns = <String>{};
  final Set<String> _selectedInputs = <String>{};

  AdvancedOperatorKind _kind = AdvancedOperatorKind.splitColumn;
  String? _selectedOption;

  @override
  void dispose() {
    _delimiter.dispose();
    _outputName.dispose();
    _matchValue.dispose();
    _replacementValue.dispose();
    _limit.dispose();
    super.dispose();
  }

  List<String> get _options => switch (_kind) {
    AdvancedOperatorKind.splitColumn => <String>['null', 'empty', 'error'],
    AdvancedOperatorKind.combineColumns => <String>[
      'propagate',
      'empty',
      'skip',
    ],
    AdvancedOperatorKind.replaceValue => <String>['ordinal', 'caseInsensitive'],
    AdvancedOperatorKind.group => <String>[
      'sum',
      'countRows',
      'countValues',
      'min',
      'max',
    ],
    AdvancedOperatorKind.nestedJoin => <String>[
      'inner',
      'left',
      'right',
      'full',
    ],
    AdvancedOperatorKind.append => <String>['strictSchema'],
    AdvancedOperatorKind.pivot => <String>[
      'none',
      'sum',
      'min',
      'max',
      'countValues',
    ],
    AdvancedOperatorKind.unpivot => <String>['includeNulls', 'omitNulls'],
  };

  String get _optionLabel => switch (_kind) {
    AdvancedOperatorKind.splitColumn => 'Missing part',
    AdvancedOperatorKind.combineColumns => 'Null handling',
    AdvancedOperatorKind.replaceValue => 'Text comparison',
    AdvancedOperatorKind.group => 'Aggregation',
    AdvancedOperatorKind.nestedJoin => 'Join type',
    AdvancedOperatorKind.append => 'Schema policy',
    AdvancedOperatorKind.pivot => 'Duplicate cell handling',
    AdvancedOperatorKind.unpivot => 'Null values',
  };

  bool get _usesDelimiter =>
      _kind == AdvancedOperatorKind.splitColumn ||
      _kind == AdvancedOperatorKind.combineColumns;

  bool get _usesOutputName =>
      _kind == AdvancedOperatorKind.splitColumn ||
      _kind == AdvancedOperatorKind.combineColumns ||
      _kind == AdvancedOperatorKind.group ||
      _kind == AdvancedOperatorKind.unpivot;

  bool get _usesReplacementValues => _kind == AdvancedOperatorKind.replaceValue;

  bool get _usesLimit =>
      _kind == AdvancedOperatorKind.nestedJoin ||
      _kind == AdvancedOperatorKind.pivot;

  int get _minimumColumns => switch (_kind) {
    AdvancedOperatorKind.splitColumn || AdvancedOperatorKind.replaceValue => 1,
    AdvancedOperatorKind.combineColumns => 2,
    AdvancedOperatorKind.group => 0,
    AdvancedOperatorKind.nestedJoin || AdvancedOperatorKind.pivot => 2,
    AdvancedOperatorKind.append => 0,
    AdvancedOperatorKind.unpivot => 2,
  };

  int get _minimumInputs => switch (_kind) {
    AdvancedOperatorKind.nestedJoin => 2,
    AdvancedOperatorKind.append => 2,
    _ => 0,
  };

  String get _columnHint => switch (_kind) {
    AdvancedOperatorKind.splitColumn ||
    AdvancedOperatorKind.replaceValue => 'Choose one source column',
    AdvancedOperatorKind.combineColumns => 'Choose columns in output order',
    AdvancedOperatorKind.group => 'Choose group keys and aggregate source',
    AdvancedOperatorKind.nestedJoin => 'Choose left and right join keys',
    AdvancedOperatorKind.append => 'Choose columns used to align schemas',
    AdvancedOperatorKind.pivot => 'Choose key, pivot and value columns',
    AdvancedOperatorKind.unpivot => 'Choose keys and value columns',
  };

  void _selectKind(AdvancedOperatorKind? value) {
    if (value == null) return;
    setState(() {
      _kind = value;
      _selectedOption = null;
      _selectedColumns.clear();
      _selectedInputs.clear();
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedColumns.length < _minimumColumns ||
        _selectedInputs.length < _minimumInputs) {
      return;
    }
    final limit = _usesLimit ? int.parse(_limit.text) : null;
    final textOptions = <String>[
      if (_usesDelimiter) _delimiter.text,
      if (_usesOutputName) _outputName.text,
      if (_usesReplacementValues) _matchValue.text,
      if (_usesReplacementValues) _replacementValue.text,
    ];
    widget.onDraft(
      LocalAdvancedOperatorDraft(
        kind: _kind,
        inputReferences: List<String>.unmodifiable(_selectedInputs),
        columnIds: List<String>.unmodifiable(_selectedColumns),
        textOptions: List<String>.unmodifiable(textOptions),
        selectedOptions: List<String>.unmodifiable(<String>[
          if (_selectedOption != null) _selectedOption!,
        ]),
        limit: limit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final options = _options;
    final selectedOption = options.contains(_selectedOption)
        ? _selectedOption
        : null;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          DropdownButtonFormField<AdvancedOperatorKind>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Transformation'),
            items: AdvancedOperatorKind.values
                .map(
                  (kind) => DropdownMenuItem<AdvancedOperatorKind>(
                    value: kind,
                    child: Text(_labelFor(kind)),
                  ),
                )
                .toList(),
            onChanged: _selectKind,
          ),
          const SizedBox(height: 12),
          Text(_columnHint, style: Theme.of(context).textTheme.labelLarge),
          _buildColumnChoices(context),
          if (_minimumColumns > 0 && _selectedColumns.length < _minimumColumns)
            const Text('Select the required columns to continue.'),
          if (_minimumInputs > 0) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              'Input references',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            _buildInputChoices(context),
            if (_selectedInputs.length < _minimumInputs)
              const Text('Select at least two input references.'),
          ],
          if (_usesDelimiter) _textField(_delimiter, 'Delimiter'),
          if (_usesOutputName) _textField(_outputName, 'Output name'),
          if (_usesReplacementValues) ...<Widget>[
            _textField(_matchValue, 'Value to replace'),
            _textField(_replacementValue, 'Replacement value'),
          ],
          DropdownButtonFormField<String>(
            initialValue: selectedOption,
            decoration: InputDecoration(labelText: _optionLabel),
            items: options
                .map(
                  (option) => DropdownMenuItem<String>(
                    value: option,
                    child: Text(option),
                  ),
                )
                .toList(),
            onChanged: (value) => setState(() => _selectedOption = value),
            validator: (value) => value == null ? 'Choose an option.' : null,
          ),
          if (_usesLimit)
            _textField(_limit, 'Maximum output size', numeric: true),
          const SizedBox(height: 16),
          FilledButton(onPressed: _submit, child: const Text('Add step draft')),
        ],
      ),
    );
  }

  Widget _buildColumnChoices(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: widget.columns
        .map(
          (column) => FilterChip(
            label: Text(column.label),
            selected: _selectedColumns.contains(column.id),
            onSelected: (selected) => setState(() {
              selected
                  ? _selectedColumns.add(column.id)
                  : _selectedColumns.remove(column.id);
            }),
          ),
        )
        .toList(),
  );

  Widget _buildInputChoices(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: widget.inputReferences
        .map(
          (reference) => FilterChip(
            label: Text(reference),
            selected: _selectedInputs.contains(reference),
            onSelected: (selected) => setState(() {
              selected
                  ? _selectedInputs.add(reference)
                  : _selectedInputs.remove(reference);
            }),
          ),
        )
        .toList(),
  );

  Widget _textField(
    TextEditingController controller,
    String label, {
    bool numeric = false,
  }) => TextFormField(
    controller: controller,
    decoration: InputDecoration(labelText: label),
    keyboardType: numeric ? TextInputType.number : TextInputType.text,
    validator: (value) {
      if (value == null || value.trim().isEmpty) return 'Enter $label.';
      if (numeric && (int.tryParse(value) == null || int.parse(value) <= 0)) {
        return 'Enter a positive whole number.';
      }
      return null;
    },
  );

  static String _labelFor(AdvancedOperatorKind kind) => switch (kind) {
    AdvancedOperatorKind.splitColumn => 'Split column',
    AdvancedOperatorKind.combineColumns => 'Combine columns',
    AdvancedOperatorKind.replaceValue => 'Replace value',
    AdvancedOperatorKind.group => 'Group rows',
    AdvancedOperatorKind.nestedJoin => 'Merge tables',
    AdvancedOperatorKind.append => 'Append tables',
    AdvancedOperatorKind.pivot => 'Pivot',
    AdvancedOperatorKind.unpivot => 'Unpivot',
  };
}
