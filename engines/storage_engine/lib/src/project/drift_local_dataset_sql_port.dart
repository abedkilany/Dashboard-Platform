import 'package:drift/drift.dart';

import 'local_dataset_sql_port.dart';
import 'project_local_dataset_store.dart';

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
    implements
        LocalDatasetSqlTransaction,
        LocalDatasetSchemaTransaction,
        LocalDatasetSourceAuthorityTransaction,
        BoundedLocalDatasetRows {
  const _DriftLocalDatasetSqlTransaction(this.database);
  final GeneratedDatabase database;
  static const datasets = 'dashboard_local_datasets_v1';
  static const rows = 'dashboard_local_dataset_rows_v1';
  static const schemas = 'dashboard_local_dataset_schema_v1';
  static const sourceAuthorities = 'dashboard_local_source_authority_v1';

  @override
  Future<void> ensureSchema() async {
    await database.customStatement('''
      CREATE TABLE IF NOT EXISTS $datasets (
        dataset_id TEXT PRIMARY KEY NOT NULL,
        project_id TEXT NOT NULL,
        source_id TEXT NOT NULL,
        row_count INTEGER NOT NULL CHECK (row_count >= 0),
        dataset_revision INTEGER NOT NULL DEFAULT 1 CHECK (dataset_revision >= 1),
        created_at_utc TEXT NOT NULL
      )
    ''');
    final datasetColumns = await database
        .customSelect('PRAGMA table_info($datasets)')
        .get();
    if (!datasetColumns.any((row) => row.data['name'] == 'dataset_revision')) {
      await database.customStatement(
        'ALTER TABLE $datasets ADD COLUMN dataset_revision '
        'INTEGER NOT NULL DEFAULT 1 CHECK (dataset_revision >= 1)',
      );
    }
    await database.customStatement('''
      CREATE TABLE IF NOT EXISTS $rows (
        dataset_id TEXT NOT NULL,
        row_index INTEGER NOT NULL CHECK (row_index >= 0),
        values_json TEXT NOT NULL,
        PRIMARY KEY (dataset_id, row_index)
      )
    ''');
    await database.customStatement('''
      CREATE TABLE IF NOT EXISTS $schemas (
        dataset_id TEXT PRIMARY KEY NOT NULL,
        columns_json TEXT NOT NULL
      )
    ''');
    await database.customStatement('''
      CREATE TABLE IF NOT EXISTS $sourceAuthorities (
        project_id TEXT NOT NULL,
        source_id TEXT NOT NULL,
        owner_principal_id TEXT NOT NULL,
        owner_role_id TEXT NOT NULL,
        incarnation_id TEXT NOT NULL,
        privacy_evidence_id TEXT NOT NULL,
        revision INTEGER NOT NULL CHECK (revision >= 1),
        privacy_label TEXT NOT NULL,
        purpose_id TEXT NOT NULL,
        audience_id TEXT NOT NULL,
        PRIMARY KEY (project_id, source_id)
      )
    ''');
    final authorityColumns = await database
        .customSelect('PRAGMA table_info($sourceAuthorities)')
        .get();
    if (!authorityColumns.any(
      (row) => row.data['name'] == 'privacy_evidence_id',
    )) {
      await database.customStatement(
        'ALTER TABLE $sourceAuthorities ADD COLUMN privacy_evidence_id '
        "TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  @override
  Future<void> insertDataset(LocalDatasetSqlRecord record) =>
      database.customStatement(
        'INSERT INTO $datasets (dataset_id, project_id, source_id, row_count, '
        'dataset_revision, created_at_utc) VALUES (?, ?, ?, ?, ?, ?)',
        [
          record.id,
          record.projectId,
          record.sourceId,
          record.rowCount,
          record.datasetRevision,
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
          'SELECT dataset_id, project_id, source_id, row_count, dataset_revision, '
          'created_at_utc FROM $datasets '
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
        row['dataset_revision'] is! int ||
        (row['dataset_revision'] as int) < 1 ||
        created == null ||
        !created.isUtc) {
      throw StateError('Local dataset metadata is invalid.');
    }
    return LocalDatasetSqlRecord(
      id: row['dataset_id'] as String,
      projectId: row['project_id'] as String,
      sourceId: row['source_id'] as String,
      rowCount: row['row_count'] as int,
      datasetRevision: row['dataset_revision'] as int,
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
  Future<List<String>> readRowsWithinBytes(
    String datasetId,
    int offset,
    int limit,
    int maxBytes,
  ) async {
    final size = await database
        .customSelect(
          'SELECT COALESCE(SUM(length(CAST(values_json AS BLOB))), 0) AS bytes FROM ('
          'SELECT values_json FROM $rows WHERE dataset_id = ? ORDER BY row_index LIMIT ? OFFSET ?)',
          variables: [
            Variable.withString(datasetId),
            Variable.withInt(limit),
            Variable.withInt(offset),
          ],
        )
        .getSingle();
    final bytes = size.data['bytes'];
    if (bytes is! int || bytes > maxBytes) {
      throw const LocalDatasetException('page_byte_limit');
    }
    return readRows(datasetId, offset, limit);
  }

  @override
  Future<void> writeDatasetSchema(String datasetId, String columnsJson) =>
      database.customStatement(
        'INSERT INTO $schemas (dataset_id, columns_json) VALUES (?, ?)',
        [datasetId, columnsJson],
      );

  @override
  Future<String?> readDatasetSchema(String datasetId) async {
    final row = await database
        .customSelect(
          'SELECT columns_json FROM $schemas WHERE dataset_id = ?',
          variables: [Variable.withString(datasetId)],
        )
        .getSingleOrNull();
    return row?.data['columns_json'] as String?;
  }

  @override
  Future<void> deleteDataset(String datasetId, String projectId) async {
    final record = await findDataset(datasetId, projectId);
    if (record == null) return;
    await database.customStatement(
      'DELETE FROM $schemas WHERE dataset_id = ?',
      [datasetId],
    );
    await database.customStatement('DELETE FROM $rows WHERE dataset_id = ?', [
      datasetId,
    ]);
    await database.customStatement(
      'DELETE FROM $datasets WHERE dataset_id = ? AND project_id = ?',
      [datasetId, projectId],
    );
  }

  @override
  Future<LocalDatasetSourceAuthorityRecord?> findSourceAuthority(
    String projectId,
    String sourceId,
  ) async {
    final rows = await database
        .customSelect(
          'SELECT owner_principal_id, owner_role_id, incarnation_id, '
          'privacy_evidence_id, revision, '
          'privacy_label, purpose_id, audience_id FROM $sourceAuthorities '
          'WHERE project_id = ? AND source_id = ?',
          variables: [
            Variable.withString(projectId),
            Variable.withString(sourceId),
          ],
        )
        .get();
    if (rows.isEmpty) return null;
    if (rows.length != 1) {
      throw StateError('Local source authority identity is ambiguous.');
    }
    final row = rows.single.data;
    if (row['owner_principal_id'] is! String ||
        row['owner_role_id'] is! String ||
        row['incarnation_id'] is! String ||
        row['privacy_evidence_id'] is! String ||
        row['revision'] is! int ||
        row['privacy_label'] is! String ||
        row['purpose_id'] is! String ||
        row['audience_id'] is! String) {
      throw StateError('Local source authority record is invalid.');
    }
    return LocalDatasetSourceAuthorityRecord(
      projectId: projectId,
      sourceId: sourceId,
      ownerPrincipalId: row['owner_principal_id'] as String,
      ownerRoleId: row['owner_role_id'] as String,
      incarnationId: row['incarnation_id'] as String,
      privacyEvidenceId: row['privacy_evidence_id'] as String,
      revision: row['revision'] as int,
      label: row['privacy_label'] as String,
      purposeId: row['purpose_id'] as String,
      audienceId: row['audience_id'] as String,
    );
  }

  @override
  Future<bool> hasDatasetsForSource(String projectId, String sourceId) async {
    final row = await database
        .customSelect(
          'SELECT COUNT(*) AS count FROM $datasets '
          'WHERE project_id = ? AND source_id = ?',
          variables: [
            Variable.withString(projectId),
            Variable.withString(sourceId),
          ],
        )
        .getSingle();
    final count = row.data['count'];
    if (count is! int || count < 0) {
      throw StateError('Local dataset count is invalid.');
    }
    return count > 0;
  }

  @override
  Future<void> insertSourceAuthority(
    LocalDatasetSourceAuthorityRecord record,
  ) async {
    await database.customStatement(
      'INSERT INTO $sourceAuthorities '
      '(project_id, source_id, owner_principal_id, owner_role_id, '
      'incarnation_id, privacy_evidence_id, revision, privacy_label, '
      'purpose_id, audience_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        record.projectId,
        record.sourceId,
        record.ownerPrincipalId,
        record.ownerRoleId,
        record.incarnationId,
        record.privacyEvidenceId,
        record.revision,
        record.label,
        record.purposeId,
        record.audienceId,
      ],
    );
  }
}
