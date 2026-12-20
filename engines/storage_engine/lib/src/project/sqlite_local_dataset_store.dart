import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'local_dataset_sql_port.dart';
import 'project_local_dataset_store.dart';

/// SQLite-backed local data source using a database dedicated to source rows.
/// The caller supplies current import/read authorization and a trusted reader.
final class SqliteLocalDatasetStore {
  SqliteLocalDatasetStore({
    required this.database,
    required this.readInput,
    required this.authorize,
    Random? random,
  }) : _random = random ?? Random.secure();

  final LocalDatasetSqlPort database;
  final ReadLocalImportRows readInput;
  final AuthorizeLocalDataset authorize;
  final Random _random;
  static const _maxStoredBytes = 512 * 1024 * 1024;
  static const _maxRowBytes = 2 * 1024 * 1024;

  Future<bool> _allowed(
    LocalDatasetOperation operation,
    String sourceId,
    String resourceId,
    OperationContext context,
  ) async {
    context.checkActive();
    try {
      final result = await authorize(operation, sourceId, resourceId, context);
      context.checkActive();
      return result;
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return false;
    }
  }

  String _project(String sourceId, OperationContext context) {
    context.checkActive();
    final project = context.projectId;
    if (project == null ||
        project.isEmpty ||
        context.principalId == null ||
        context.principalId!.isEmpty ||
        context.roleId == null ||
        context.roleId!.isEmpty ||
        sourceId.isEmpty ||
        !context.sourceScope.contains(sourceId)) {
      throw const LocalDatasetException('scope_denied');
    }
    return project;
  }

  Future<LocalDatasetRef> importFile({
    required InputRef input,
    required LocalImportFormat format,
    required String sourceId,
    required OperationContext context,
    int byteLimit = ProjectLocalDatasetStore.maxInputBytes,
    int rowLimit = ProjectLocalDatasetStore.maxRows,
  }) async {
    final project = _project(sourceId, context);
    if (input.value.isEmpty ||
        byteLimit < 1 ||
        byteLimit > ProjectLocalDatasetStore.maxInputBytes ||
        rowLimit < 1 ||
        rowLimit > ProjectLocalDatasetStore.maxRows) {
      throw const LocalDatasetException('invalid_limits');
    }
    final id = List<String>.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    if (!await _allowed(
      LocalDatasetOperation.importData,
      sourceId,
      input.value,
      context,
    )) {
      throw const LocalDatasetException('authorization_denied');
    }
    var count = 0;
    var total = 0;
    var committed = false;
    var handedOff = false;
    try {
      await database.transaction((tx) async {
        await tx.ensureSchema();
        if (await tx.findDataset(id, project) != null) {
          throw const LocalDatasetException('identity_conflict');
        }
        await tx.insertDataset(
          LocalDatasetSqlRecord(
            id: id,
            projectId: project,
            sourceId: sourceId,
            rowCount: 0,
            createdAtUtc: DateTime.now().toUtc(),
          ),
        );
        await for (final row in readInput(input, format, byteLimit, context)) {
          context.checkActive();
          if (count >= rowLimit ||
              row.isEmpty ||
              row.length > 4096 ||
              row.keys.any((key) => key.isEmpty || key.length > 256) ||
              row.values.any(
                (value) =>
                    value != null &&
                    value is! String &&
                    value is! bool &&
                    value is! num,
              ) ||
              row.values.any(
                (value) => value is String && value.length > 1024 * 1024,
              ) ||
              row.values.any((value) => value is num && !value.isFinite)) {
            throw const LocalDatasetException('row_limit_or_type');
          }
          final encoded = jsonEncode(row);
          final bytes = utf8.encode(encoded).length;
          if (bytes > _maxRowBytes || bytes > _maxStoredBytes - total) {
            throw const LocalDatasetException('dataset_limit');
          }
          total += bytes;
          await tx.insertRow(id, count, encoded);
          count++;
          if (count % 256 == 0 &&
              !await _allowed(
                LocalDatasetOperation.importData,
                sourceId,
                input.value,
                context,
              )) {
            throw const LocalDatasetException('authorization_denied');
          }
        }
        if (!await _allowed(
          LocalDatasetOperation.importData,
          sourceId,
          input.value,
          context,
        )) {
          throw const LocalDatasetException('authorization_denied');
        }
        await tx.setRowCount(id, project, count);
      });
      committed = true;
      if (!await _allowed(
        LocalDatasetOperation.importData,
        sourceId,
        input.value,
        context,
      )) {
        throw const LocalDatasetException('authorization_denied');
      }
      handedOff = true;
      return LocalDatasetRef(id: id, sourceId: sourceId, rows: count);
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on LocalDatasetException {
      rethrow;
    } on Object {
      throw const LocalDatasetException('import_failed');
    } finally {
      if (committed && !handedOff) {
        try {
          await database.transaction((tx) => tx.deleteDataset(id, project));
        } on Object {
          throw const LocalDatasetException('cleanup_failed');
        }
      }
    }
  }

  Stream<Map<String, Object?>> readRows(
    LocalDatasetRef ref,
    OperationContext context,
  ) async* {
    final project = _project(ref.sourceId, context);
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(ref.id) ||
        ref.rows < 0 ||
        ref.rows > ProjectLocalDatasetStore.maxRows) {
      throw const LocalDatasetException('invalid_identity');
    }
    if (!await _allowed(
      LocalDatasetOperation.readData,
      ref.sourceId,
      ref.id,
      context,
    )) {
      throw const LocalDatasetException('authorization_denied');
    }
    final initial = await database.transaction((tx) async {
      await tx.ensureSchema();
      return tx.findDataset(ref.id, project);
    });
    if (initial == null ||
        initial.sourceId != ref.sourceId ||
        initial.rowCount != ref.rows) {
      throw const LocalDatasetException('dataset_unavailable');
    }
    for (var offset = 0; offset < ref.rows; offset += 256) {
      if (!await _allowed(
        LocalDatasetOperation.readData,
        ref.sourceId,
        ref.id,
        context,
      )) {
        throw const LocalDatasetException('authorization_denied');
      }
      final limit = ref.rows - offset < 256 ? ref.rows - offset : 256;
      final page = await database.transaction((tx) async {
        await tx.ensureSchema();
        final record = await tx.findDataset(ref.id, project);
        if (record == null ||
            record.sourceId != ref.sourceId ||
            record.rowCount != ref.rows) {
          throw const LocalDatasetException('dataset_unavailable');
        }
        final values = await tx.readRows(ref.id, offset, limit);
        if (values.length != limit)
          throw const LocalDatasetException('dataset_invalid');
        return values;
      });
      if (!await _allowed(
        LocalDatasetOperation.readData,
        ref.sourceId,
        ref.id,
        context,
      )) {
        throw const LocalDatasetException('authorization_denied');
      }
      for (final encoded in page) {
        if (!await _allowed(
          LocalDatasetOperation.readData,
          ref.sourceId,
          ref.id,
          context,
        )) {
          throw const LocalDatasetException('authorization_denied');
        }
        context.checkActive();
        if (encoded.length > _maxRowBytes)
          throw const LocalDatasetException('dataset_invalid');
        final value = jsonDecode(encoded);
        if (value is! Map<String, Object?>)
          throw const LocalDatasetException('dataset_invalid');
        yield Map<String, Object?>.unmodifiable(value);
      }
    }
  }
}
