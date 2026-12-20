import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:flutter/material.dart';

import 'native_local_import.dart';

/// Presents the host picker and writes a dataset through the SQLite store.
final class LocalImportWorkspace extends StatefulWidget {
  const LocalImportWorkspace({
    super.key,
    required this.localImport,
    required this.newContext,
  });

  final NativeLocalImport localImport;
  final OperationContext Function() newContext;

  @override
  State<LocalImportWorkspace> createState() => _LocalImportWorkspaceState();
}

final class _LocalImportWorkspaceState extends State<LocalImportWorkspace> {
  LocalImportFormat _format = LocalImportFormat.csv;
  bool _busy = false;
  String? _status;
  OperationContext? _active;

  Future<void> _import() async {
    final context = widget.newContext();
    _active = context;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final imported = await widget.localImport.pickAndImport(_format, context);
      if (mounted) {
        setState(
          () => _status = imported == null
              ? 'No input file selected.'
              : 'Imported ${imported.rows} rows.',
        );
      }
    } on OperationCancelled {
      if (mounted) setState(() => _status = 'Import cancelled.');
    } on Object {
      if (mounted) setState(() => _status = 'Import failed.');
    } finally {
      _active = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _active?.cancellation.cancel();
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
        if (_busy) const LinearProgressIndicator(),
        if (_status case final status?)
          Semantics(liveRegion: true, child: Text(status)),
      ],
    ),
  );
}
