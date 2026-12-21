import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'local_dataset_schema.dart';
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
            datasetRevision: 1,
            createdAtUtc: DateTime.now().toUtc(),
          ),
        );
        final columns = tx is LocalDatasetSchemaTransaction
            ? LocalDatasetSchema()
            : null;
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
          columns?.addRow(row);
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
        final schema = columns?.encode();
        if (schema != null && tx is LocalDatasetSchemaTransaction) {
          await (tx as LocalDatasetSchemaTransaction).writeDatasetSchema(
            id,
            schema,
          );
        }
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

  /// Resolves a stable, source-scoped projection from a published import.
  Future<List<QueryColumn>> describe(
    LocalDatasetRef ref,
    OperationContext context,
  ) async {
    final project = _project(ref.sourceId, context);
    await _requireReadable(ref, context);
    final stored = await database.transaction((transaction) async {
      await transaction.ensureSchema();
      await _requireRecord(transaction, ref, project);
      return transaction is LocalDatasetSchemaTransaction
          ? (transaction as LocalDatasetSchemaTransaction).readDatasetSchema(
              ref.id,
            )
          : null;
    });
    var encoded = stored;
    if (encoded == null) {
      // Older datasets predate schema metadata. Reconstruct only through the
      // same authorized, bounded row stream used for ordinary reads.
      final schema = LocalDatasetSchema();
      await for (final row in readRows(ref, context)) {
        schema.addRow(row);
      }
      encoded = schema.encode();
      if (encoded == null)
        throw const LocalDatasetException('schema_unavailable');
    }
    await _requireReadable(ref, context);
    return List<QueryColumn>.unmodifiable(
      LocalDatasetSchema.decode(encoded).entries.map(
        (entry) => QueryColumn(
          id: 'local:${ref.id}:${base64Url.encode(utf8.encode(entry.key))}',
          name: entry.key,
          logicalType: entry.value,
        ),
      ),
    );
  }

  /// Reads one page of stable typed columns without scanning preceding rows.
  Future<QueryBatch> readPage({
    required LocalDatasetRef ref,
    required List<ColumnId> projection,
    required int offset,
    required int limit,
    required OperationContext context,
  }) async {
    final project = _project(ref.sourceId, context);
    final maxBytes = min(
      context.budget?.maxBytes ?? _maxRowBytes,
      _maxRowBytes,
    );
    if (offset < 0 ||
        offset > ref.rows ||
        limit < 1 ||
        limit > 500 ||
        limit > (context.budget?.maxRows ?? 500) ||
        maxBytes < 1 ||
        projection.isEmpty ||
        projection.length > 256 ||
        projection.toSet().length != projection.length) {
      throw const LocalDatasetException('page_scope_denied');
    }
    final selectedIds = List<ColumnId>.of(projection);
    final schema = await describe(ref, context);
    final byId = {for (final column in schema) column.id: column};
    if (selectedIds.any((id) => !byId.containsKey(id))) {
      throw const LocalDatasetException('column_unavailable');
    }
    final columns = selectedIds.map((id) => byId[id]!).toList(growable: false);
    final count = min(limit, ref.rows - offset);
    await _requireReadable(ref, context);
    final encoded = await database.transaction<List<String>>((
      transaction,
    ) async {
      await _requireRecord(transaction, ref, project);
      if (count == 0) return const [];
      if (transaction is BoundedLocalDatasetRows) {
        return (transaction as BoundedLocalDatasetRows).readRowsWithinBytes(
          ref.id,
          offset,
          count,
          maxBytes,
        );
      }
      final result = <String>[];
      var remaining = maxBytes;
      for (var index = 0; index < count; index++) {
        final raw = (await transaction.readRows(
          ref.id,
          offset + index,
          1,
        )).single;
        remaining -= utf8.encode(raw).length;
        if (remaining < 0) throw const LocalDatasetException('page_byte_limit');
        result.add(raw);
      }
      return result;
    });
    if (encoded.length != count)
      throw const LocalDatasetException('dataset_invalid');
    var bytes = 0;
    final rows = <List<TypedValue>>[];
    for (final raw in encoded) {
      await _requireReadable(ref, context);
      bytes += utf8.encode(raw).length;
      if (bytes > maxBytes)
        throw const LocalDatasetException('page_byte_limit');
      final value = jsonDecode(raw);
      if (value is! Map<String, Object?>) {
        throw const LocalDatasetException('dataset_invalid');
      }
      rows.add([
        for (final column in columns)
          LocalDatasetSchema.typedValue(column.logicalType, value[column.name]),
      ]);
    }
    await _requireReadable(ref, context);
    final next = offset + count;
    return QueryBatch(
      columns: columns,
      rows: rows,
      partial: next < ref.rows,
      continuation: next < ref.rows ? next.toString() : null,
    );
  }

  Future<void> _requireRecord(
    LocalDatasetSqlTransaction transaction,
    LocalDatasetRef ref,
    String project,
  ) async {
    final record = await transaction.findDataset(ref.id, project);
    if (record == null ||
        record.sourceId != ref.sourceId ||
        record.rowCount != ref.rows) {
      throw const LocalDatasetException('dataset_unavailable');
    }
  }

  Future<void> _requireReadable(
    LocalDatasetRef ref,
    OperationContext context,
  ) async {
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
  }

  Stream<Map<String, Object?>> readRows(
    LocalDatasetRef ref,
    OperationContext context,
  ) async* {
    final project = _project(ref.sourceId, context);
    await _requireReadable(ref, context);
    await database.transaction((transaction) async {
      await transaction.ensureSchema();
      await _requireRecord(transaction, ref, project);
    });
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
        await _requireRecord(tx, ref, project);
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
