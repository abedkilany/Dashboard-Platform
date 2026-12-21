/// Transactional persistence for isolated imported-source datasets. This port must
/// be backed by a database file separate from the project metadata database.
abstract interface class LocalDatasetSqlPort {
  Future<T> transaction<T>(
    Future<T> Function(LocalDatasetSqlTransaction tx) action,
  );
}

abstract interface class LocalDatasetSqlTransaction {
  Future<void> ensureSchema();
  Future<void> insertDataset(LocalDatasetSqlRecord record);
  Future<void> insertRow(String datasetId, int index, String json);
  Future<void> setRowCount(String datasetId, String projectId, int rowCount);
  Future<LocalDatasetSqlRecord?> findDataset(
    String datasetId,
    String projectId,
  );
  Future<List<String>> readRows(String datasetId, int offset, int limit);
  Future<void> deleteDataset(String datasetId, String projectId);
}

final class LocalDatasetSqlRecord {
  const LocalDatasetSqlRecord({
    required this.id,
    required this.projectId,
    required this.sourceId,
    required this.rowCount,
    required this.createdAtUtc,
  });
  final String id;
  final String projectId;
  final String sourceId;
  final int rowCount;
  final DateTime createdAtUtc;
}

/// Optional schema metadata for SQLite adapters that support typed reads.
abstract interface class LocalDatasetSchemaTransaction {
  Future<void> writeDatasetSchema(String datasetId, String columnsJson);
  Future<String?> readDatasetSchema(String datasetId);
}

/// Allows the database to check serialized size before returning row contents.
abstract interface class BoundedLocalDatasetRows {
  Future<List<String>> readRowsWithinBytes(
    String datasetId,
    int offset,
    int limit,
    int maxBytes,
  );
}
