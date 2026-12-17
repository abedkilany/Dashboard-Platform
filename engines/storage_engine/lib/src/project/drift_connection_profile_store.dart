import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:drift/drift.dart';

import 'project_database.dart';

/// Drift statements and row codecs for project-scoped profiles. Call these
/// methods through the same database transaction as project persistence.
final class DriftConnectionProfileStore {
  const DriftConnectionProfileStore(this.database);

  final GeneratedDatabase database;

  Future<void> ensureSchema() async {
    await database.customStatement('''
      CREATE TABLE IF NOT EXISTS dashboard_connection_profiles (
        project_id TEXT NOT NULL,
        id TEXT NOT NULL,
        incarnation_id TEXT NOT NULL,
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
        FOREIGN KEY (project_id) REFERENCES $projectTableName(id) ON DELETE CASCADE
      )
    ''');
    final columns = await database
        .customSelect('PRAGMA table_info(dashboard_connection_profiles)')
        .get();
    if (!columns.any((row) => row.data['name'] == 'incarnation_id')) {
      await database.customStatement(
        'ALTER TABLE dashboard_connection_profiles '
        'ADD COLUMN incarnation_id TEXT',
      );
      for (final row
          in await database
              .customSelect(
                'SELECT project_id, id FROM dashboard_connection_profiles '
                'WHERE incarnation_id IS NULL OR incarnation_id = ?',
                variables: [Variable.withString('')],
              )
              .get()) {
        await database.customStatement(
          'UPDATE dashboard_connection_profiles SET incarnation_id = ? '
          'WHERE project_id = ? AND id = ? AND '
          '(incarnation_id IS NULL OR incarnation_id = ?)',
          [
            Variable.withString(_newIncarnationId()),
            Variable.withString(row.data['project_id']! as String),
            Variable.withString(row.data['id']! as String),
            Variable.withString(''),
          ],
        );
      }
    }
    await database.customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS dashboard_profiles_project_name
      ON dashboard_connection_profiles (project_id, name_key)
    ''');
    await database.customStatement('''
      CREATE INDEX IF NOT EXISTS dashboard_profiles_project_id
      ON dashboard_connection_profiles (project_id, id)
    ''');
  }

  Future<ConnectionProfile?> findProfile(String projectId, String id) async {
    final row = await database
        .customSelect(
          'SELECT project_id, id, incarnation_id, name, provider_id, endpoint_uri, database_name, credential_id, '
          'credential_provider_id, parameters_json, revision '
          'FROM dashboard_connection_profiles WHERE project_id = ? AND id = ?',
          variables: [Variable.withString(projectId), Variable.withString(id)],
        )
        .getSingleOrNull();
    return row == null ? null : _decode(row.data);
  }

  Future<List<ConnectionProfile>> allProfiles(String projectId) async {
    final rows = await database
        .customSelect(
          'SELECT project_id, id, incarnation_id, name, provider_id, endpoint_uri, database_name, credential_id, '
          'credential_provider_id, parameters_json, revision '
          'FROM dashboard_connection_profiles WHERE project_id = ? '
          'ORDER BY lower(name), id',
          variables: [Variable.withString(projectId)],
        )
        .get();
    return rows.map((row) => _decode(row.data)).toList(growable: false);
  }

  Future<ConnectionProfile?> findProfileByName(
    String projectId,
    String name,
  ) async {
    final row = await database
        .customSelect(
          'SELECT project_id, id, incarnation_id, name, provider_id, endpoint_uri, database_name, credential_id, '
          'credential_provider_id, parameters_json, revision '
          'FROM dashboard_connection_profiles WHERE project_id = ? AND name_key = ?',
          variables: [
            Variable.withString(projectId),
            Variable.withString(name.trim().toLowerCase()),
          ],
        )
        .getSingleOrNull();
    return row == null ? null : _decode(row.data);
  }

  Future<void> insertProfile(ConnectionProfile profile) =>
      database.customStatement(
        'INSERT INTO dashboard_connection_profiles '
        '(project_id, id, incarnation_id, name, name_key, provider_id, endpoint_uri, database_name, credential_id, '
        'credential_provider_id, parameters_json, revision) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        _variables(profile),
      );

  Future<bool> replaceProfile(
    ConnectionProfile profile, {
    required int expectedRevision,
  }) async {
    final changed = await database.customUpdate(
      'UPDATE dashboard_connection_profiles SET name = ?, name_key = ?, provider_id = ?, '
      'endpoint_uri = ?, database_name = ?, credential_id = ?, credential_provider_id = ?, '
      'parameters_json = ?, revision = ? '
      'WHERE project_id = ? AND id = ? AND incarnation_id = ? AND revision = ?',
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
        Variable.withString(profile.incarnationId),
        Variable.withInt(expectedRevision),
      ],
    );
    return changed == 1;
  }

  Future<bool> removeProfile(
    String projectId,
    String id, {
    required String expectedIncarnationId,
    required int expectedRevision,
  }) async {
    final changed = await database.customUpdate(
      'DELETE FROM dashboard_connection_profiles '
      'WHERE project_id = ? AND id = ? AND incarnation_id = ? AND revision = ?',
      variables: [
        Variable.withString(projectId),
        Variable.withString(id),
        Variable.withString(expectedIncarnationId),
        Variable.withInt(expectedRevision),
      ],
    );
    return changed == 1;
  }

  List<Variable<Object>> _variables(ConnectionProfile profile) => [
    Variable.withString(profile.projectId),
    Variable.withString(profile.id),
    Variable.withString(profile.incarnationId),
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

  ConnectionProfile _decode(Map<String, Object?> row) {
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
        incarnationId: _requireIncarnation(row['incarnation_id']),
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
}

String _requireIncarnation(Object? value) {
  if (value is! String || !isValidProfileIncarnationId(value)) {
    throw const FormatException();
  }
  return value;
}

String _newIncarnationId() {
  final random = Random.secure();
  return List<String>.generate(
    32,
    (_) => random.nextInt(16).toRadixString(16),
    growable: false,
  ).join();
}
