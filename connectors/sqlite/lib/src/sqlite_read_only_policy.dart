/// Validated input for the eventual native SQLite provider.
///
/// This policy is not a database driver. The host adapter must apply the
/// returned mode at open time and independently deny mutating operations.
final class SqliteReadOnlyPolicy {
  const SqliteReadOnlyPolicy._(this.databasePath);

  /// Validates a caller supplied plain path without creating it.
  ///
  /// Only a path is accepted: callers cannot pass `file:` URIs or URI query /
  /// fragment options such as mode, create, or extension-loading flags. The
  /// native adapter constructs its own read-only URI/options from this path.
  /// Existence, symlink and platform-specific path checks happen at open time.
  static SqliteReadOnlyPolicy validate(String databasePath) {
    final trimmed = databasePath.trim();
    if (trimmed.isEmpty ||
        databasePath.contains('\u0000') ||
        trimmed.toLowerCase().startsWith('file:') ||
        trimmed.contains('?') ||
        trimmed.contains('#')) {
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
  String toString() =>
      'SQLite database path must be a plain path without URI options';
}
