import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dashboard_query_engine/query_engine.dart'
    show ImportedDatasetQuery;
import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:file_picker/file_picker.dart';

import 'local_import_reader.dart';

final class NativeLocalImport {
  NativeLocalImport({
    required Directory appPrivateDirectory,
    required this.authorize,
    required this.sourceId,
    required OperationContext ownerContext,
    required Future<SecretMaterial?> Function() readEncryptionKey,
  }) : _database = NativeLocalDatasetDatabase.encrypted(
         _projectDirectory(appPrivateDirectory, ownerContext.projectId),
         readEncryptionKey,
       ),
       _inputLimit = ProjectLocalDatasetStore.maxInputBytes,
       _owner = (
         ownerContext.projectId,
         ownerContext.principalId,
         ownerContext.roleId,
       );

  final NativeLocalDatasetDatabase _database;
  final AuthorizeLocalDataset authorize;
  final String sourceId;
  final int _inputLimit;
  final (String?, String?, String?) _owner;
  final _random = Random.secure();
  Future<LocalDatasetRef?>? _active;
  OperationContext? _activeContext;
  bool _closed = false;
  final _queries = <Completer<void>, CancellationToken>{};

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
        !_owns(context) ||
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
      byteLimit: _inputLimit,
    );
  }

  /// D03 queries the separately stored imported rows through the same current
  /// read authority as the import service.
  Future<EngineResult<QueryBatch>> query({
    required LocalDatasetRef dataset,
    required QueryPlan plan,
    required int offset,
    required int limit,
    required OperationContext context,
  }) async {
    if (_closed ||
        !_owns(context) ||
        dataset.sourceId != sourceId ||
        _queries.length >= 4)
      return _queryDenied;
    final completion = Completer<void>();
    _queries[completion] = context.cancellation;
    final store = _readStore();
    try {
      final schema = await store.describe(dataset, context);
      return await const ImportedDatasetQuery().execute(
        plan: plan,
        sourceId: dataset.sourceId,
        tableId: dataset.id,
        schema: schema,
        offset: offset,
        pageLimit: limit,
        context: context,
        readPage:
            ({
              required projection,
              required offset,
              required limit,
              required context,
            }) => store.readPage(
              ref: dataset,
              projection: projection,
              offset: offset,
              limit: limit,
              context: context,
            ),
      );
    } on Object {
      return _queryDenied;
    } finally {
      _queries.remove(completion);
      completion.complete();
    }
  }

  /// Reads the persisted imported schema through current source authorization.
  Future<List<QueryColumn>> describe(
    LocalDatasetRef dataset,
    OperationContext context,
  ) async {
    if (_closed || !_owns(context) || dataset.sourceId != sourceId) {
      throw const LocalDatasetException('scope_denied');
    }
    context.checkActive();
    return _readStore().describe(dataset, context);
  }

  SqliteLocalDatasetStore _readStore() => SqliteLocalDatasetStore(
    database: _database.port,
    readInput: (_, _, _, _) =>
        throw const LocalDatasetException('input_unavailable'),
    authorize: authorize,
  );

  static const _queryDenied = EngineResult<QueryBatch>.failure(
    EngineFailure(
      code: 'query.imported_source_unavailable',
      message: 'The current imported source query is unavailable.',
    ),
  );

  bool _owns(OperationContext context) =>
      (context.projectId, context.principalId, context.roleId) == _owner;

  static Directory _projectDirectory(Directory base, String? projectId) {
    if (projectId == null || projectId.isEmpty) {
      throw const LocalDatasetException('scope_denied');
    }
    final bytes = utf8.encode(projectId);
    if (bytes.length > 128) throw const LocalDatasetException('scope_denied');
    final suffix = base64Url.encode(bytes);
    return Directory.fromUri(base.absolute.uri.resolve('projects/$suffix/'));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _activeContext?.cancellation.cancel();
    final queries = Map.of(_queries);
    for (final token in queries.values) {
      token.cancel();
    }
    try {
      await _active;
    } on Exception {
      // The import caller receives the error. Close after its cleanup finishes.
    } finally {
      await Future.wait(queries.keys.map((query) => query.future));
      await _database.close();
    }
  }
}
