import 'dart:async';

import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'authorized_import_source.dart';
import 'native_local_import.dart';

/// Presents the host picker and writes a dataset through the SQLite store.
final class LocalImportWorkspace extends StatefulWidget {
  const LocalImportWorkspace({
    super.key,
    required this.localImport,
    required this.newContext,
    this.registerDataset,
    this.releaseRegisteredResult,
    this.canRegisterDataset,
    this.adoptRegisteredResult,
  });

  final NativeLocalImport localImport;
  final OperationContext Function() newContext;
  final Future<EngineResult<QueryResultRef>> Function(
    String datasetId,
    OperationContext context,
  )?
  registerDataset;
  final Future<void> Function(QueryResultRef, OperationContext)?
  releaseRegisteredResult;
  final bool Function()? canRegisterDataset;
  final Future<bool> Function(
    String datasetId, QueryResultRef ref, OperationContext context,
  )? adoptRegisteredResult;

  @override
  State<LocalImportWorkspace> createState() => _LocalImportWorkspaceState();
}

final class _LocalImportWorkspaceState extends State<LocalImportWorkspace> {
  late final AuthorizedImportSource _source = AuthorizedImportSource(
    sourceId: widget.localImport.sourceId,
    describe: widget.localImport.describe,
    execute: widget.localImport.query,
  );
  LocalImportFormat _format = LocalImportFormat.csv;
  LocalDatasetRef? _dataset;
  QueryBatch? _preview;
  bool _busy = false;
  String? _status;
  OperationContext? _active;
  QueryResultRef? _registered;
  OperationContext? _registeredContext;

  Future<void> _import() async {
    final context = widget.newContext();
    _active = context;
    setState(() {
      _busy = true;
      _status = null;
      _dataset = null;
      _preview = null;
    });
    _source.clear();
    try {
      final imported = await widget.localImport.pickAndImport(_format, context);
      if (mounted) {
        if (imported == null) {
          setState(() => _status = 'No input file selected.');
        } else if (!_source.register(imported)) {
          setState(() => _status = 'Imported dataset is unavailable.');
        } else {
          setState(() {
            _dataset = imported;
            _preview = null;
            _status = 'Imported ${imported.rows} rows.';
          });
        }
      }
    } on OperationCancelled {
      _clearData();
      if (mounted) setState(() => _status = 'Import cancelled.');
    } on Object {
      _clearData();
      if (mounted) setState(() => _status = 'Import failed.');
    } finally {
      _active = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _query() async {
    final dataset = _dataset;
    if (dataset == null || _busy) return;
    final context = widget.newContext();
    _active = context;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final result = await _source.queryFirstPage(
        datasetId: dataset.id,
        context: context,
      );
      if (!mounted) return;
      if (result is EngineSuccess<QueryBatch>) {
        setState(() {
          _preview = result.value;
          _status =
              'Authorized local query returned ${result.value.rows.length} rows.';
        });
      } else {
        _clearData();
        setState(() {
          _status = 'Current local data authorization is unavailable.';
        });
      }
    } on OperationCancelled {
      _clearData();
      if (mounted) setState(() => _status = 'Query cancelled.');
    } on Object {
      _clearData();
      if (mounted) setState(() => _status = 'Local query failed.');
    } finally {
      _active = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _register() async {
    final dataset = _dataset;
    final register = widget.registerDataset;
    if (dataset == null || register == null || _busy) return;
    final context = widget.newContext();
    _active = context;
    setState(() {
      _busy = true;
      _status = null;
    });
    QueryResultRef? produced;
    try {
      final result = await register(dataset.id, context);
      if (result is EngineSuccess<QueryResultRef>) produced = result.value;
      context.checkActive();
      if (result is! EngineSuccess<QueryResultRef>) {
        if (mounted) setState(() => _status = 'Import result registration was denied.');
        return;
      }
      if (!mounted) return;
      final adopt = widget.adoptRegisteredResult;
      if (adopt != null) {
        if (!await adopt(dataset.id, result.value, context)) {
          if (mounted) setState(() => _status = 'Import selection was denied.');
          return;
        }
        // The project selection now owns this lease across route lifetimes.
        produced = null;
        if (mounted) {
          setState(() => _status = 'Import selected for M transformations.');
        }
        return;
      }
      final old = _registered;
      final oldContext = _registeredContext;
      _registered = produced;
      produced = null;
      _registeredContext = context;
      if (old != null && oldContext != null) {
        await widget.releaseRegisteredResult?.call(old, oldContext);
      }
      if (mounted) {
        setState(
          () => _status = 'Import registered for authorized composite queries.',
        );
      }
    } on Object {
      if (mounted) {
        setState(() => _status = 'Import result registration is unavailable.');
      }
    } finally {
      if (produced != null) {
        await widget.releaseRegisteredResult?.call(produced, context);
      }
      _active = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  String _previewText(QueryBatch batch) {
    final columns = batch.columns.take(12).toList(growable: false);
    final lines = <String>[
      columns.map((column) => column.name).join(' | '),
      for (final row in batch.rows.take(16))
        row
            .take(columns.length)
            .map((value) {
              final text = switch (value) {
                NullValue() => 'NULL',
                BooleanValue(:final value) => value ? 'true' : 'false',
                IntegerValue(:final value) => value.toString(),
                DecimalValue(:final value) => value,
                TextValue(:final value) => value,
                DateTimeValue(:final value) => value.toIso8601String(),
                DateOnlyValue(:final value) => value,
                TimeOnlyValue(:final value) => value,
                BinaryValue() => '[binary omitted]',
              };
              return text.length <= 128 ? text : '${text.substring(0, 128)}…';
            })
            .join(' | '),
      if (batch.columns.length > columns.length)
        'Only the first ${columns.length} columns are shown.',
      if (batch.rows.length > 16)
        'Only the first 16 rows are shown in this view.',
    ];
    return lines.join('\n');
  }

  void _clearData() {
    final dataset = _dataset;
    if (dataset != null) _source.unregister(dataset.id);
    _source.clear();
    final registered = _registered;
    final registeredContext = _registeredContext;
    _registered = null;
    _registeredContext = null;
    if (registered != null && registeredContext != null) {
      unawaited(
        widget.releaseRegisteredResult?.call(registered, registeredContext),
      );
    }
    if (mounted) {
      setState(() {
        _dataset = null;
        _preview = null;
      });
    } else {
      _dataset = null;
      _preview = null;
    }
  }

  @override
  void dispose() {
    _active?.cancellation.cancel();
    _source.clear();
    final registered = _registered;
    final registeredContext = _registeredContext;
    if (registered != null && registeredContext != null) {
      unawaited(
        widget.releaseRegisteredResult?.call(registered, registeredContext),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButton<LocalImportFormat>(
          value: _format,
          onChanged: _busy
              ? null
              : (format) {
                  if (format != null) setState(() => _format = format);
                },
          items: [
            for (final format in LocalImportFormat.values)
              DropdownMenuItem(
                value: format,
                child: Text(format.name.toUpperCase()),
              ),
          ],
        ),
        FilledButton(
          onPressed: _busy ? null : _import,
          child: const Text('Choose file and import'),
        ),
        if (_dataset != null)
          FilledButton(
            onPressed: _busy ? null : _query,
            child: const Text('Query imported data'),
          ),
        if (_dataset != null &&
            widget.registerDataset != null &&
            (widget.canRegisterDataset?.call() ?? true))
          FilledButton(
            onPressed: _busy ? null : _register,
            child: const Text('Register for authorized composite queries'),
          ),
        if (_busy) const LinearProgressIndicator(),
        if (_status case final status?)
          Semantics(liveRegion: true, child: Text(status)),
        if (_preview case final batch?)
          SelectableText(
            'Local query preview only; it is not a registered trusted result.\n'
            '${_previewText(batch)}',
          ),
      ],
    ),
  );
}
