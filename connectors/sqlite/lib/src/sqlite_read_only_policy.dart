/// Validated input for the eventual native SQLite provider.
///
/// This policy is not a database driver. The host adapter must apply the
/// returned mode at open time and independently deny mutating operations.
final class SqliteReadOnlyPolicy {
  const SqliteReadOnlyPolicy._(this.databasePath);

  /// Validates a caller supplied local database path without creating it.
  ///
  /// Existence and filesystem permissions are checked by the native adapter
  /// when opening. Empty paths are rejected here so a provider cannot
  /// accidentally interpret them as an in-memory or create-new database.
  static SqliteReadOnlyPolicy validate(String databasePath) {
    if (databasePath.trim().isEmpty) {
      throw const InvalidSqlitePath();
    }
    return SqliteReadOnlyPolicy._(databasePath);
  }

  final String databasePath;

  /// Provider-neutral invariant consumed by the host adapter.
  bool get readOnly => true;
  bool get createIfMissing => false;
  bool get loadExtensions => false;
}

final class InvalidSqlitePath implements Exception {
  const InvalidSqlitePath();
  @override
  String toString() => 'SQLite database path must not be empty';
}
