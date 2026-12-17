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
    await _database.customStatement('PRAGMA foreign_keys = ON');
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
    await _database.customStatement('''
      CREATE TABLE IF NOT EXISTS dashboard_connection_profiles (
        project_id TEXT NOT NULL,
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        name_key TEXT NOT NULL,
        provider_id TEXT NOT NULL,
        endpoint_uri TEXT NOT NULL,
        database_name TEXT,
        credential_id TEXT,
        credential_provider_id TEXT,
        parameters_json TEXT NOT NULL,
        revision INTEGER NOT NULL,
        PRIMARY KEY (project_id, id),
        FOREIGN KEY (project_id) REFERENCES $tableName(id) ON DELETE CASCADE
      )
    ''');
    await _database.customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS dashboard_profiles_project_name
      ON dashboard_connection_profiles (project_id, name_key)
    ''');
    await _database.customStatement('''
      CREATE INDEX IF NOT EXISTS dashboard_profiles_project_id
      ON dashboard_connection_profiles (project_id, id)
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
  Future<ConnectionProfile?> findProfile(String projectId, String id) async {
    final row = await database
        .customSelect(
          'SELECT project_id, id, name, provider_id, endpoint_uri, database_name, credential_id, '
          'credential_provider_id, parameters_json, revision '
          'FROM dashboard_connection_profiles WHERE project_id = ? AND id = ?',
          variables: [Variable.withString(projectId), Variable.withString(id)],
        )
        .getSingleOrNull();
    return row == null ? null : _decodeProfile(row.data);
  }

  @override
  Future<List<ConnectionProfile>> allProfiles(String projectId) async {
    final rows = await database
        .customSelect(
          'SELECT project_id, id, name, provider_id, endpoint_uri, database_name, credential_id, '
          'credential_provider_id, parameters_json, revision '
          'FROM dashboard_connection_profiles WHERE project_id = ? '
          'ORDER BY lower(name), id',
          variables: [Variable.withString(projectId)],
        )
        .get();
    return rows.map((row) => _decodeProfile(row.data)).toList(growable: false);
  }

  @override
  Future<ConnectionProfile?> findProfileByName(
    String projectId,
    String name,
  ) async {
    final row = await database
        .customSelect(
          'SELECT project_id, id, name, provider_id, endpoint_uri, database_name, credential_id, '
          'credential_provider_id, parameters_json, revision '
          'FROM dashboard_connection_profiles WHERE project_id = ? AND name_key = ?',
          variables: [
            Variable.withString(projectId),
            Variable.withString(name.trim().toLowerCase()),
          ],
        )
        .getSingleOrNull();
    return row == null ? null : _decodeProfile(row.data);
  }

  @override
  Future<void> insertProfile(ConnectionProfile profile) =>
      database.customStatement(
        'INSERT INTO dashboard_connection_profiles '
        '(project_id, id, name, name_key, provider_id, endpoint_uri, database_name, credential_id, '
        'credential_provider_id, parameters_json, revision) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        _profileVariables(profile),
      );

  @override
  Future<bool> replaceProfile(
    ConnectionProfile profile, {
    required int expectedRevision,
  }) async {
    final changed = await database.customUpdate(
      'UPDATE dashboard_connection_profiles SET name = ?, name_key = ?, provider_id = ?, '
      'endpoint_uri = ?, database_name = ?, credential_id = ?, credential_provider_id = ?, '
      'parameters_json = ?, revision = ? '
      'WHERE project_id = ? AND id = ? AND revision = ?',
      variables: [
        Variable.withString(profile.name),
        Variable.withString(profile.name.trim().toLowerCase()),
        Variable.withString(profile.providerId),
        Variable.withString(profile.endpoint.toString()),
        _nullableString(profile.database),
        _nullableString(profile.credential?.id),
        _nullableString(profile.credential?.providerId),
        Variable.withString(jsonEncode(_encodeParameters(profile.parameters))),
        Variable.withInt(profile.revision),
        Variable.withString(profile.projectId),
        Variable.withString(profile.id),
        Variable.withInt(expectedRevision),
      ],
    );
    return changed == 1;
  }

  @override
  Future<bool> removeProfile(
    String projectId,
    String id, {
    required int expectedRevision,
  }) async {
    final changed = await database.customUpdate(
      'DELETE FROM dashboard_connection_profiles '
      'WHERE project_id = ? AND id = ? AND revision = ?',
      variables: [
        Variable.withString(projectId),
        Variable.withString(id),
        Variable.withInt(expectedRevision),
      ],
    );
    return changed == 1;
  }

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

  List<Variable<Object>> _profileVariables(ConnectionProfile profile) => [
    Variable.withString(profile.projectId),
    Variable.withString(profile.id),
    Variable.withString(profile.name),
    Variable.withString(profile.name.trim().toLowerCase()),
    Variable.withString(profile.providerId),
    Variable.withString(profile.endpoint.toString()),
    _nullableString(profile.database),
    _nullableString(profile.credential?.id),
    _nullableString(profile.credential?.providerId),
    Variable.withString(jsonEncode(_encodeParameters(profile.parameters))),
    Variable.withInt(profile.revision),
  ];

  Variable<Object> _nullableString(String? value) =>
      value == null ? const Variable(null) : Variable.withString(value);

  Map<String, Object?> _encodeParameters(
    Map<String, ConnectionParameterValue?> parameters,
  ) => {
    for (final entry in parameters.entries)
      entry.key: switch (entry.value) {
        null => null,
        TextParameterValue(:final value) => {'type': 'text', 'value': value},
        IntegerParameterValue(:final value) => {
          'type': 'integer',
          'value': value,
        },
        DecimalParameterValue(:final value) => {
          'type': 'decimal',
          'value': value,
        },
        BooleanParameterValue(:final value) => {
          'type': 'boolean',
          'value': value,
        },
        UriParameterValue(:final value) => {
          'type': 'uri',
          'value': value.toString(),
        },
      },
  };

  ConnectionProfile _decodeProfile(Map<String, Object?> row) {
    try {
      final rawParams = jsonDecode(row['parameters_json']! as String);
      if (rawParams is! Map<String, Object?>) throw const FormatException();
      final credentialId = row['credential_id'] as String?;
      final credentialProviderId = row['credential_provider_id'] as String?;
      if ((credentialId == null) != (credentialProviderId == null)) {
        throw const FormatException();
      }
      return ConnectionProfile(
        id: row['id']! as String,
        projectId: row['project_id']! as String,
        name: row['name']! as String,
        providerId: row['provider_id']! as String,
        endpoint: Uri.parse(row['endpoint_uri']! as String),
        database: row['database_name'] as String?,
        credential: credentialId == null
            ? null
            : CredentialReference(
                id: credentialId,
                providerId: credentialProviderId!,
              ),
        parameters: {
          for (final entry in rawParams.entries)
            entry.key: _decodeParameter(entry.value),
        },
        revision: row['revision']! as int,
      );
    } on Object catch (error) {
      throw StorageException(
        StorageErrorCode.invalidDocument,
        'Stored profile is malformed (${error.runtimeType}).',
      );
    }
  }

  ConnectionParameterValue? _decodeParameter(Object? raw) {
    if (raw == null) return null;
    if (raw is! Map<String, Object?>) throw const FormatException();
    final value = raw['value'];
    return switch (raw['type']) {
      'text' when value is String => TextParameterValue(value),
      'integer' when value is int => IntegerParameterValue(value),
      'decimal' when value is num && value.isFinite => DecimalParameterValue(
        value.toDouble(),
      ),
      'boolean' when value is bool => BooleanParameterValue(value),
      'uri' when value is String => UriParameterValue(Uri.parse(value)),
      _ => throw const FormatException(),
    };
  }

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
