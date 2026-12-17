import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:drift/drift.dart';

import 'project_database.dart';

/// Drift-backed metadata table. The caller supplies the platform-composed
/// GeneratedDatabase (normally using the approved drift_flutter executor).
/// No source rows, cache payloads, or credential values are stored here.
final class DriftProjectDatabase implements ProjectDatabase {
  DriftProjectDatabase(this._database);

  static const tableName = 'dashboard_projects';
  final GeneratedDatabase _database;

  /// Creates the private metadata table when it is absent. Safe to call during
  /// application bootstrap; the DDL is idempotent and does not touch sources.
  Future<void> ensureSchema() async {
    await _database.customStatement('''
      CREATE TABLE IF NOT EXISTS $tableName (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        schema_version INTEGER NOT NULL,
        revision INTEGER NOT NULL,
        updated_at_utc TEXT NOT NULL,
        data_json TEXT NOT NULL
      )
    ''');
    await _database.customStatement('''
      CREATE INDEX IF NOT EXISTS dashboard_projects_updated_at
      ON $tableName (updated_at_utc)
    ''');
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(ProjectTransaction tx) action,
  ) async {
    await ensureSchema();
    return _database.transaction(
      () async => action(_DriftProjectTransaction(_database)),
    );
  }
}

final class _DriftProjectTransaction implements ProjectTransaction {
  const _DriftProjectTransaction(this.database);
  final GeneratedDatabase database;

  @override
  Future<StoredProject?> findProject(String id) async {
    final row = await database
        .customSelect(
          'SELECT id, name, schema_version, revision, updated_at_utc, data_json '
          'FROM ${DriftProjectDatabase.tableName} WHERE id = ?',
          variables: [Variable.withString(id)],
        )
        .getSingleOrNull();
    return row == null ? null : _decode(row.data);
  }

  @override
  Future<List<StoredProject>> allProjects() async {
    final rows = await database
        .customSelect(
          'SELECT id, name, schema_version, revision, updated_at_utc, data_json '
          'FROM ${DriftProjectDatabase.tableName} ORDER BY updated_at_utc DESC, id ASC',
        )
        .get();
    return rows.map((row) => _decode(row.data)).toList(growable: false);
  }

  @override
  Future<void> insertProject(StoredProject project) => database.customStatement(
    'INSERT INTO ${DriftProjectDatabase.tableName} '
    '(id, name, schema_version, revision, updated_at_utc, data_json) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    _variables(project),
  );

  @override
  Future<bool> replaceProject(
    StoredProject project, {
    required int expectedRevision,
  }) async {
    final changed = await database.customUpdate(
      'UPDATE ${DriftProjectDatabase.tableName} '
      'SET name = ?, schema_version = ?, revision = ?, updated_at_utc = ?, data_json = ? '
      'WHERE id = ? AND revision = ?',
      variables: [
        Variable.withString(project.name),
        Variable.withInt(project.schemaVersion),
        Variable.withInt(project.revision),
        Variable.withString(project.updatedAt.toUtc().toIso8601String()),
        Variable.withString(jsonEncode(project.data)),
        Variable.withString(project.id),
        Variable.withInt(expectedRevision),
      ],
    );
    return changed == 1;
  }

  @override
  Future<bool> removeProject(String id, {required int expectedRevision}) async {
    final changed = await database.customUpdate(
      'DELETE FROM ${DriftProjectDatabase.tableName} WHERE id = ? AND revision = ?',
      variables: [Variable.withString(id), Variable.withInt(expectedRevision)],
    );
    return changed == 1;
  }

  List<Variable<Object>> _variables(StoredProject project) => [
    Variable.withString(project.id),
    Variable.withString(project.name),
    Variable.withInt(project.schemaVersion),
    Variable.withInt(project.revision),
    Variable.withString(project.updatedAt.toUtc().toIso8601String()),
    Variable.withString(jsonEncode(project.data)),
  ];

  StoredProject _decode(Map<String, Object?> row) {
    final Object? data;
    try {
      data = jsonDecode(row['data_json']! as String);
    } on FormatException catch (error) {
      throw StorageException(
        StorageErrorCode.invalidDocument,
        'Stored project JSON is corrupt: ${error.message}',
      );
    } on Object {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Stored project row contains invalid field types.',
      );
    }
    final updatedAt = DateTime.tryParse(row['updated_at_utc']! as String);
    if (data is! Map<String, Object?> ||
        updatedAt == null ||
        !updatedAt.isUtc) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Stored project row is malformed.',
      );
    }
    return StoredProject(
      id: row['id']! as String,
      name: row['name']! as String,
      schemaVersion: row['schema_version']! as int,
      revision: row['revision']! as int,
      updatedAt: updatedAt,
      data: Map<String, Object?>.unmodifiable(data),
    );
  }
}
