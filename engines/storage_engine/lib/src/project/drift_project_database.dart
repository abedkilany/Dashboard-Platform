import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:drift/drift.dart';

import 'drift_connection_profile_store.dart';
import 'project_database.dart';

/// Drift-backed metadata table. The caller supplies the platform-composed
/// GeneratedDatabase (normally using the approved drift_flutter executor).
/// No source rows, cache payloads, or credential values are stored here.
final class DriftProjectDatabase implements ProjectDatabase {
  DriftProjectDatabase(this._database);

  static const tableName = projectTableName;
  final GeneratedDatabase _database;

  /// Creates the private metadata table when it is absent. Safe to call during
  /// application bootstrap; the DDL is idempotent and does not touch sources.
  /// Schema changes and legacy backfill commit or roll back together.
  Future<void> ensureSchema() async {
    await _database.customStatement('PRAGMA foreign_keys = ON');
    await _database.transaction(() async {
      await _database.customStatement('''
      CREATE TABLE IF NOT EXISTS $tableName (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        schema_version INTEGER NOT NULL,
        revision INTEGER NOT NULL,
        model_revision INTEGER NOT NULL DEFAULT 0,
        updated_at_utc TEXT NOT NULL,
        data_json TEXT NOT NULL,
        refs_json TEXT NOT NULL DEFAULT '[]'
      )
    ''');
      await _database.customStatement('''
      CREATE INDEX IF NOT EXISTS dashboard_projects_updated_at
      ON $tableName (updated_at_utc)
    ''');
      await DriftConnectionProfileStore(_database).ensureSchema();
    });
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
  _DriftProjectTransaction(this.database)
    : profiles = DriftConnectionProfileStore(database);
  final GeneratedDatabase database;
  final DriftConnectionProfileStore profiles;

  @override
  Future<StoredProject?> findProject(String id) async {
    final row = await database
        .customSelect(
          'SELECT id, name, schema_version, revision, model_revision, updated_at_utc, data_json, refs_json '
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
          'SELECT id, name, schema_version, revision, model_revision, updated_at_utc, data_json, refs_json '
          'FROM ${DriftProjectDatabase.tableName} ORDER BY updated_at_utc DESC, id ASC',
        )
        .get();
    return rows.map((row) => _decode(row.data)).toList(growable: false);
  }

  @override
  Future<void> insertProject(StoredProject project) => database.customStatement(
    'INSERT INTO ${DriftProjectDatabase.tableName} '
    '(id, name, schema_version, revision, model_revision, updated_at_utc, data_json, refs_json) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    _variables(project),
  );

  @override
  Future<ConnectionProfile?> findProfile(String projectId, String id) =>
      profiles.findProfile(projectId, id);

  @override
  Future<List<ConnectionProfile>> allProfiles(String projectId) =>
      profiles.allProfiles(projectId);

  @override
  Future<ConnectionProfile?> findProfileByName(String projectId, String name) =>
      profiles.findProfileByName(projectId, name);

  @override
  Future<void> insertProfile(ConnectionProfile profile) =>
      profiles.insertProfile(profile);

  @override
  Future<bool> replaceProfile(
    ConnectionProfile profile, {
    required int expectedRevision,
  }) => profiles.replaceProfile(profile, expectedRevision: expectedRevision);

  @override
  Future<bool> removeProfile(
    String projectId,
    String id, {
    required String expectedIncarnationId,
    required int expectedRevision,
  }) => profiles.removeProfile(
    projectId,
    id,
    expectedIncarnationId: expectedIncarnationId,
    expectedRevision: expectedRevision,
  );

  @override
  Future<bool> replaceProject(
    StoredProject project, {
    required int expectedRevision,
  }) async {
    final changed = await database.customUpdate(
      'UPDATE ${DriftProjectDatabase.tableName} '
      'SET name = ?, schema_version = ?, revision = ?, model_revision = ?, '
      'updated_at_utc = ?, data_json = ?, refs_json = ? '
      'WHERE id = ? AND revision = ?',
      variables: [
        Variable.withString(project.name),
        Variable.withInt(project.schemaVersion),
        Variable.withInt(project.revision),
        Variable.withInt(project.modelRevision),
        Variable.withString(project.updatedAt.toUtc().toIso8601String()),
        Variable.withString(jsonEncode(project.data)),
        Variable.withString(jsonEncode(_encodeRefs(project.refs))),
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
    Variable.withInt(project.modelRevision),
    Variable.withString(project.updatedAt.toUtc().toIso8601String()),
    Variable.withString(jsonEncode(project.data)),
    Variable.withString(jsonEncode(_encodeRefs(project.refs))),
  ];

  StoredProject _decode(Map<String, Object?> row) {
    final Object? data;
    final Object? refs;
    try {
      data = jsonDecode(row['data_json']! as String);
      refs = jsonDecode(row['refs_json']! as String);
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
        refs is! List<Object?> ||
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
      modelRevision: row['model_revision']! as int,
      refs: _decodeRefs(refs),
    );
  }

  List<Map<String, String>> _encodeRefs(List<ProjectReference> refs) => [
    for (final ref in refs) {'kind': ref.kind, 'id': ref.id},
  ];

  List<ProjectReference> _decodeRefs(List<Object?> refs) => [
    for (final item in refs)
      if (item is Map<String, Object?> &&
          item['kind'] is String &&
          item['id'] is String)
        ProjectReference(
          kind: item['kind']! as String,
          id: item['id']! as String,
        )
      else
        throw const StorageException(
          StorageErrorCode.invalidDocument,
          'Stored project reference is malformed.',
        ),
  ];
}
