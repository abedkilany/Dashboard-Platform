import 'package:drift/drift.dart';

import 'local_dataset_sql_port.dart';

/// SQLite adapter over a dedicated GeneratedDatabase. Never pass the
/// GeneratedDatabase used by DriftProjectDatabase here.
final class DriftLocalDatasetSqlPort implements LocalDatasetSqlPort {
  const DriftLocalDatasetSqlPort(this.database);
  final GeneratedDatabase database;

  @override
  Future<T> transaction<T>(
    Future<T> Function(LocalDatasetSqlTransaction tx) action,
  ) => database.transaction(
    () => action(_DriftLocalDatasetSqlTransaction(database)),
  );
}

final class _DriftLocalDatasetSqlTransaction
    implements LocalDatasetSqlTransaction {
  const _DriftLocalDatasetSqlTransaction(this.database);
  final GeneratedDatabase database;
  static const datasets = 'dashboard_local_datasets_v1';
  static const rows = 'dashboard_local_dataset_rows_v1';

  @override
  Future<void> ensureSchema() async {
    await database.customStatement('''
      CREATE TABLE IF NOT EXISTS $datasets (
        dataset_id TEXT PRIMARY KEY NOT NULL,
        project_id TEXT NOT NULL,
        source_id TEXT NOT NULL,
        row_count INTEGER NOT NULL CHECK (row_count >= 0),
        created_at_utc TEXT NOT NULL
      )
    ''');
    await database.customStatement('''
      CREATE TABLE IF NOT EXISTS $rows (
        dataset_id TEXT NOT NULL,
        row_index INTEGER NOT NULL CHECK (row_index >= 0),
        values_json TEXT NOT NULL,
        PRIMARY KEY (dataset_id, row_index)
      )
    ''');
  }

  @override
  Future<void> insertDataset(
    LocalDatasetSqlRecord record,
  ) => database.customStatement(
    'INSERT INTO $datasets (dataset_id, project_id, source_id, row_count, created_at_utc) '
    'VALUES (?, ?, ?, ?, ?)',
    [
      record.id,
      record.projectId,
      record.sourceId,
      record.rowCount,
      record.createdAtUtc.toUtc().toIso8601String(),
    ],
  );

  @override
  Future<void> insertRow(
    String datasetId,
    int index,
    String json,
  ) => database.customStatement(
    'INSERT INTO $rows (dataset_id, row_index, values_json) VALUES (?, ?, ?)',
    [datasetId, index, json],
  );

  @override
  Future<void> setRowCount(String datasetId, String projectId, int rowCount) =>
      database.customStatement(
        'UPDATE $datasets SET row_count = ? '
        'WHERE dataset_id = ? AND project_id = ?',
        [rowCount, datasetId, projectId],
      );

  @override
  Future<LocalDatasetSqlRecord?> findDataset(
    String datasetId,
    String projectId,
  ) async {
    final result = await database
        .customSelect(
          'SELECT dataset_id, project_id, source_id, row_count, created_at_utc FROM $datasets '
          'WHERE dataset_id = ? AND project_id = ?',
          variables: [
            Variable.withString(datasetId),
            Variable.withString(projectId),
          ],
        )
        .get();
    if (result.isEmpty) return null;
    if (result.length != 1)
      throw StateError('Local dataset identity is ambiguous.');
    final row = result.single.data;
    final created = DateTime.tryParse(row['created_at_utc'] as String? ?? '');
    if (row['dataset_id'] is! String ||
        row['project_id'] is! String ||
        row['source_id'] is! String ||
        row['row_count'] is! int ||
        created == null ||
        !created.isUtc) {
      throw StateError('Local dataset metadata is invalid.');
    }
    return LocalDatasetSqlRecord(
      id: row['dataset_id'] as String,
      projectId: row['project_id'] as String,
      sourceId: row['source_id'] as String,
      rowCount: row['row_count'] as int,
      createdAtUtc: created,
    );
  }

  @override
  Future<List<String>> readRows(String datasetId, int offset, int limit) async {
    if (offset < 0 || limit < 1 || limit > 1000)
      throw ArgumentError('Invalid dataset page.');
    final result = await database
        .customSelect(
          'SELECT values_json FROM $rows WHERE dataset_id = ? ORDER BY row_index LIMIT ? OFFSET ?',
          variables: [
            Variable.withString(datasetId),
            Variable.withInt(limit),
            Variable.withInt(offset),
          ],
        )
        .get();
    return List.unmodifiable(
      result.map((row) {
        final value = row.data['values_json'];
        if (value is! String) throw StateError('Local dataset row is invalid.');
        return value;
      }),
    );
  }

  @override
  Future<void> deleteDataset(String datasetId, String projectId) async {
    final record = await findDataset(datasetId, projectId);
    if (record == null) return;
    await database.customStatement('DELETE FROM $rows WHERE dataset_id = ?', [
      datasetId,
    ]);
    await database.customStatement(
      'DELETE FROM $datasets WHERE dataset_id = ? AND project_id = ?',
      [datasetId, projectId],
    );
  }
}
