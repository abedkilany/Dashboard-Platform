import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

/// Catalog picker presentation. Authorization and provider work stay in the
/// discovery use case; the widget receives only the already-scoped state.
final class CatalogSelectionPanel extends StatelessWidget {
  const CatalogSelectionPanel({
    super.key,
    required this.databases,
    required this.selectedDatabaseId,
    required this.schema,
    required this.selectedObjectId,
    required this.selectedColumns,
    required this.preview,
    required this.previewAllowed,
    required this.busy,
    required this.onDatabaseChanged,
    required this.onObjectChanged,
    required this.onColumnChanged,
    required this.onPreview,
    this.errorMessage,
    this.onNextDatabases,
    this.onNextObjects,
    this.onFirstObjects,
  });

  final List<CatalogDatabase> databases;
  final String? selectedDatabaseId;
  final SchemaSnapshot? schema;
  final String? selectedObjectId;
  final Set<ColumnId> selectedColumns;
  final QueryBatch? preview;
  final bool previewAllowed;
  final bool busy;
  final String? errorMessage;
  final ValueChanged<String?> onDatabaseChanged;
  final ValueChanged<String?> onObjectChanged;
  final void Function(ColumnId id, bool selected) onColumnChanged;
  final VoidCallback onPreview;
  final VoidCallback? onNextDatabases;
  final VoidCallback? onNextObjects;
  final VoidCallback? onFirstObjects;

  @override
  Widget build(BuildContext context) {
    final selectedTable = _selectedTable;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('Choose data', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey(selectedDatabaseId),
              initialValue: databases.any((db) => db.id == selectedDatabaseId)
                  ? selectedDatabaseId
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Database'),
              items: databases
                  .map(
                    (database) => DropdownMenuItem<String>(
                      value: database.id,
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              database.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          _VisibilityTag(value: _visibility(database)),
                        ],
                      ),
                    ),
                  )
                  .toList(growable: false),
              onChanged: busy ? null : onDatabaseChanged,
            ),
            if (onNextDatabases != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: busy ? null : onNextDatabases,
                  child: const Text('Next databases'),
                ),
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey((selectedDatabaseId, selectedObjectId)),
              initialValue: _hasSelectedTable ? selectedObjectId : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Table or view'),
              items: (schema?.tables ?? const <SchemaTable>[])
                  .map(
                    (table) => DropdownMenuItem<String>(
                      value: table.id,
                      child: Text(
                        table.physicalName,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(growable: false),
              onChanged: busy ? null : onObjectChanged,
            ),
            if (onNextObjects != null || onFirstObjects != null)
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  if (onFirstObjects != null)
                    TextButton(
                      onPressed: busy ? null : onFirstObjects,
                      child: const Text('First tables or views'),
                    ),
                  if (onNextObjects != null)
                    TextButton(
                      onPressed: busy ? null : onNextObjects,
                      child: const Text('Next tables or views'),
                    ),
                ],
              ),
            if (busy) ...<Widget>[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (errorMessage != null) ...<Widget>[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  errorMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
            if (selectedTable != null) ...<Widget>[
              const SizedBox(height: 8),
              Text('Columns', style: Theme.of(context).textTheme.titleMedium),
              for (final column in selectedTable.columns)
                CheckboxListTile(
                  dense: true,
                  value: selectedColumns.contains(column.id),
                  title: Text(column.physicalName),
                  subtitle: Text(_columnType(column)),
                  onChanged: busy
                      ? null
                      : (selected) =>
                            onColumnChanged(column.id, selected ?? false),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.icon(
                  onPressed:
                      !busy && previewAllowed && selectedColumns.isNotEmpty
                      ? onPreview
                      : null,
                  icon: const Icon(Icons.preview_outlined),
                  label: const Text('Preview selected rows'),
                ),
              ),
            ],
            if (preview != null) ...<Widget>[
              const SizedBox(height: 16),
              _PreviewTable(batch: preview!),
            ],
          ],
        ),
      ),
    );
  }

  SchemaTable? get _selectedTable {
    for (final table in schema?.tables ?? const <SchemaTable>[]) {
      if (table.id == selectedObjectId) return table;
    }
    return null;
  }

  bool get _hasSelectedTable => _selectedTable != null;

  String _columnType(SchemaColumn column) {
    final parts = <String>[column.logicalType];
    if (column.precision != null) {
      parts.add(
        column.scale == null
            ? '${column.precision}'
            : '${column.precision}, ${column.scale}',
      );
    }
    if (!column.nullable) parts.add('required');
    return parts.join(' · ');
  }

  String _visibility(CatalogDatabase database) =>
      switch (database.providerMetadata['visibility']) {
        'accessible' => 'Accessible',
        'inaccessible' => 'Inaccessible',
        _ => 'Unknown',
      };
}

final class _VisibilityTag extends StatelessWidget {
  const _VisibilityTag({required this.value});
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
    ),
    child: Text(value, style: Theme.of(context).textTheme.labelSmall),
  );
}

final class _PreviewTable extends StatelessWidget {
  const _PreviewTable({required this.batch});

  final QueryBatch batch;

  @override
  Widget build(BuildContext context) {
    if (batch.columns.isEmpty) return const Text('No preview columns.');
    if (batch.rows.isEmpty) return const Text('No rows in this preview page.');
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columns: batch.columns
            .map((column) => DataColumn(label: Text(column.name)))
            .toList(growable: false),
        rows: batch.rows
            .map(
              (row) => DataRow(
                cells: row
                    .map((value) => DataCell(Text(_valueText(value))))
                    .toList(growable: false),
              ),
            )
            .toList(growable: false),
      ),
    );
  }

  String _valueText(TypedValue value) => switch (value) {
    NullValue() => 'NULL',
    BooleanValue(:final value) => value.toString(),
    IntegerValue(:final value) => value.toString(),
    DecimalValue(:final value) => value,
    TextValue(:final value) => value,
    DateTimeValue(:final value) => value.toIso8601String(),
    DateOnlyValue(:final value) => value,
    TimeOnlyValue(:final value) => value,
    BinaryValue(:final value) => '[${value.length} bytes]',
  };
}
