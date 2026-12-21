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
    required this.datasetRevision,
    required this.createdAtUtc,
  });
  final String id;
  final String projectId;
  final String sourceId;
  final int rowCount;

  /// Immutable published dataset revision. Reimport creates a new dataset ID.
  final int datasetRevision;
  final DateTime createdAtUtc;
}

/// Optional schema metadata for SQLite adapters that support typed reads.
abstract interface class LocalDatasetSchemaTransaction {
  Future<void> writeDatasetSchema(String datasetId, String columnsJson);
  Future<String?> readDatasetSchema(String datasetId);
}

/// Persisted owner-only authority for a local import source. This is separate
/// from project metadata and cannot be inferred from a caller-provided bool.
abstract interface class LocalDatasetSourceAuthorityTransaction {
  Future<LocalDatasetSourceAuthorityRecord?> findSourceAuthority(
    String projectId,
    String sourceId,
  );
  Future<bool> hasDatasetsForSource(String projectId, String sourceId);
  Future<void> insertSourceAuthority(LocalDatasetSourceAuthorityRecord record);
}

final class LocalDatasetSourceAuthorityRecord {
  const LocalDatasetSourceAuthorityRecord({
    required this.projectId,
    required this.sourceId,
    required this.ownerPrincipalId,
    required this.ownerRoleId,
    required this.incarnationId,
    required this.privacyEvidenceId,
    required this.revision,
    required this.label,
    required this.purposeId,
    required this.audienceId,
  });

  final String projectId;
  final String sourceId;
  final String ownerPrincipalId;
  final String ownerRoleId;
  final String incarnationId;
  final String privacyEvidenceId;
  final int revision;
  final String label;
  final String purposeId;
  final String audienceId;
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
