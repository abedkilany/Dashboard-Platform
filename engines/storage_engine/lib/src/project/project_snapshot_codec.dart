import 'dart:convert';

/// A persisted project envelope. The payload is JSON data owned by the
/// project-specific serializers; credentials must only appear as vault refs.
final class ProjectSnapshot {
  const ProjectSnapshot({
    required this.projectId,
    required this.schemaVersion,
    required this.revision,
    required this.updatedAtUtc,
    required this.payload,
  });

  final String projectId;
  final int schemaVersion;
  final int revision;
  final DateTime updatedAtUtc;
  final Map<String, Object?> payload;
}

/// Encodes the versioned project envelope and rejects incompatible data before
/// a persistence adapter can mutate the store.
final class ProjectSnapshotCodec {
  const ProjectSnapshotCodec({this.currentSchemaVersion = 1});

  final int currentSchemaVersion;

  String encode(ProjectSnapshot snapshot) {
    validate(snapshot);
    return jsonEncode(<String, Object?>{
      'schemaVersion': snapshot.schemaVersion,
      'projectId': snapshot.projectId,
      'revision': snapshot.revision,
      'updatedAtUtc': snapshot.updatedAtUtc.toUtc().toIso8601String(),
      'payload': snapshot.payload,
    });
  }

  void validate(ProjectSnapshot snapshot) {
    if (snapshot.schemaVersion != currentSchemaVersion) {
      throw ProjectFormatException(
        'Cannot write schema ${snapshot.schemaVersion}; expected '
        '$currentSchemaVersion.',
      );
    }
    if (snapshot.projectId.trim().isEmpty || snapshot.revision < 0) {
      throw const ProjectFormatException(
        'Project identity or revision is invalid.',
      );
    }
    _rejectSecretFields(snapshot.payload);
    jsonEncode(snapshot.payload);
  }

  ProjectSnapshot decode(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw ProjectFormatException(
        'Project document is not valid JSON: ${error.message}',
      );
    }
    if (decoded is! Map<String, Object?>) {
      throw const ProjectFormatException(
        'Project document must be a JSON object.',
      );
    }
    final version = decoded['schemaVersion'];
    if (version is! int || version < 1) {
      throw const ProjectFormatException(
        'Project schema version is missing or invalid.',
      );
    }
    if (version > currentSchemaVersion) {
      throw UnsupportedProjectSchemaException(version, currentSchemaVersion);
    }
    if (version != currentSchemaVersion) {
      throw UnsupportedProjectSchemaException(version, currentSchemaVersion);
    }
    final projectId = decoded['projectId'];
    final revision = decoded['revision'];
    final updatedAt = decoded['updatedAtUtc'];
    final payload = decoded['payload'];
    if (projectId is! String ||
        projectId.trim().isEmpty ||
        revision is! int ||
        revision < 0 ||
        updatedAt is! String ||
        payload is! Map<String, Object?>) {
      throw const ProjectFormatException(
        'Project metadata is incomplete or invalid.',
      );
    }
    final parsedTime = DateTime.tryParse(updatedAt);
    if (parsedTime == null || !parsedTime.isUtc) {
      throw const ProjectFormatException('Project timestamp must be UTC.');
    }
    _rejectSecretFields(payload);
    return ProjectSnapshot(
      projectId: projectId,
      schemaVersion: version,
      revision: revision,
      updatedAtUtc: parsedTime,
      payload: payload,
    );
  }

  void _rejectSecretFields(Object? value, [String path = r'$']) {
    if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is String && _secretKeys.contains(key.toLowerCase())) {
          throw ProjectFormatException(
            'Secret-bearing field is forbidden at $path.$key.',
          );
        }
        _rejectSecretFields(entry.value, '$path.$key');
      }
    } else if (value is Iterable) {
      var index = 0;
      for (final item in value) {
        _rejectSecretFields(item, '$path[${index++}]');
      }
    }
  }
}

const _secretKeys = <String>{
  'password',
  'secret',
  'clientsecret',
  'accesstoken',
  'refreshtoken',
};

class ProjectFormatException implements Exception {
  const ProjectFormatException(this.message);
  final String message;
  @override
  String toString() => 'ProjectFormatException: $message';
}

final class UnsupportedProjectSchemaException extends ProjectFormatException {
  UnsupportedProjectSchemaException(this.actual, this.supported)
    : super(
        'Project schema $actual is not supported; current schema is $supported.',
      );

  final int actual;
  final int supported;
}
