import 'package:dashboard_contracts/dashboard_contracts.dart';

/// A single version step. Migration implementations should be pure, bounded,
/// and never alter source data or introduce secret material.
abstract interface class ProjectDataMigration {
  int get fromVersion;
  int get toVersion;
  Map<String, Object?> migrate(Map<String, Object?> data);
}

final class ProjectMigrationRegistry {
  ProjectMigrationRegistry({required Iterable<ProjectDataMigration> migrations})
    : _steps = Map<int, ProjectDataMigration>.unmodifiable({
        for (final migration in migrations) migration.fromVersion: migration,
      }) {
    if (_steps.length != migrations.length ||
        _steps.values.any((step) => step.toVersion != step.fromVersion + 1)) {
      throw ArgumentError(
        'Migrations must have unique, consecutive version steps.',
      );
    }
  }

  final Map<int, ProjectDataMigration> _steps;

  Map<String, Object?> migrate({
    required int fromVersion,
    required int toVersion,
    required Map<String, Object?> data,
  }) {
    if (fromVersion < 1 || toVersion < fromVersion) {
      throw ArgumentError('Migration version range is invalid.');
    }
    var version = fromVersion;
    var value = Map<String, Object?>.of(data);
    while (version < toVersion) {
      final step = _steps[version];
      if (step == null || step.toVersion != version + 1) {
        throw StorageException(
          StorageErrorCode.unsupportedSchema,
          'No migration is registered from schema $version.',
        );
      }
      value = Map<String, Object?>.of(
        step.migrate(Map<String, Object?>.unmodifiable(value)),
      );
      version = step.toVersion;
    }
    return Map<String, Object?>.unmodifiable(value);
  }
}
