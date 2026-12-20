import 'dart:io';
import 'dart:math';

import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:file_picker/file_picker.dart';

import 'local_import_reader.dart';

final class NativeLocalImport {
  NativeLocalImport({
    required Directory appPrivateDirectory,
    required this.authorize,
    required this.sourceId,
  }) : _database = NativeLocalDatasetDatabase(appPrivateDirectory);

  final NativeLocalDatasetDatabase _database;
  final AuthorizeLocalDataset authorize;
  final String sourceId;
  final _random = Random.secure();
  Future<LocalDatasetRef?>? _active;
  OperationContext? _activeContext;
  bool _closed = false;

  Future<LocalDatasetRef?> pickAndImport(
    LocalImportFormat format,
    OperationContext context,
  ) async {
    context.checkActive();
    final projectId = context.projectId;
    final principalId = context.principalId;
    final roleId = context.roleId;
    if (_closed ||
        _active != null ||
        projectId == null ||
        projectId.isEmpty ||
        principalId == null ||
        principalId.isEmpty ||
        roleId == null ||
        roleId.isEmpty ||
        sourceId.isEmpty ||
        !context.sourceScope.contains(sourceId)) {
      throw const LocalDatasetException('scope_denied');
    }

    _activeContext = context;
    final active = _pickAndImport(format, context);
    _active = active;
    try {
      return await active;
    } finally {
      _active = null;
      _activeContext = null;
    }
  }

  Future<LocalDatasetRef?> _pickAndImport(
    LocalImportFormat format,
    OperationContext context,
  ) async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: [format.name],
    );
    context.checkActive();
    if (file == null) return null;
    if (file.extension?.toLowerCase() != format.name) {
      throw const LocalDatasetException('unsupported_file');
    }
    final input = InputRef(
      List<String>.generate(
        16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join(),
    );
    final store = composeSqliteLocalImport(
      database: _database.port,
      openInput: (candidate, operation) {
        operation.checkActive();
        if (!identical(candidate, input) || !identical(operation, context)) {
          throw const LocalDatasetException('input_unavailable');
        }
        return file.readAsByteStream();
      },
      authorize: authorize,
    );
    return store.importFile(
      input: input,
      format: format,
      sourceId: sourceId,
      context: context,
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _activeContext?.cancellation.cancel();
    try {
      await _active;
    } on Exception {
      // The import caller receives the error. Close after its cleanup finishes.
    } finally {
      await _database.close();
    }
  }
}
