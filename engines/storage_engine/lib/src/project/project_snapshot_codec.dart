import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// A persisted project envelope. The payload is JSON data owned by the
/// project-specific serializers; credentials must only appear as vault refs.
final class ProjectSnapshot {
  const ProjectSnapshot({
    required this.projectId,
    required this.schemaVersion,
    required this.revision,
    required this.updatedAtUtc,
    required this.payload,
    this.modelRevision = 0,
    this.refs = const <ProjectReference>[],
  });

  final String projectId;
  final int schemaVersion;
  final int revision;
  final DateTime updatedAtUtc;
  final Map<String, Object?> payload;
  final int modelRevision;
  final List<ProjectReference> refs;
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
      'modelRevision': snapshot.modelRevision,
      'refs': [
        for (final ref in snapshot.refs) {'kind': ref.kind, 'id': ref.id},
      ],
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
    if (snapshot.projectId.trim().isEmpty ||
        snapshot.revision < 0 ||
        snapshot.modelRevision < 0 ||
        snapshot.refs.any(
          (ref) => ref.kind.trim().isEmpty || ref.id.trim().isEmpty,
        )) {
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
    final modelRevision = decoded['modelRevision'] ?? 0;
    final refs = decoded['refs'] ?? const <Object?>[];
    final updatedAt = decoded['updatedAtUtc'];
    final payload = decoded['payload'];
    if (projectId is! String ||
        projectId.trim().isEmpty ||
        revision is! int ||
        revision < 0 ||
        modelRevision is! int ||
        modelRevision < 0 ||
        refs is! List<Object?> ||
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
    final projectRefs = <ProjectReference>[];
    for (final ref in refs) {
      if (ref is! Map<String, Object?> ||
          ref['kind'] is! String ||
          (ref['kind']! as String).trim().isEmpty ||
          ref['id'] is! String ||
          (ref['id']! as String).trim().isEmpty) {
        throw const ProjectFormatException('Project reference is malformed.');
      }
      projectRefs.add(
        ProjectReference(
          kind: ref['kind']! as String,
          id: ref['id']! as String,
        ),
      );
    }
    return ProjectSnapshot(
      projectId: projectId,
      schemaVersion: version,
      revision: revision,
      updatedAtUtc: parsedTime,
      payload: payload,
      modelRevision: modelRevision,
      refs: List<ProjectReference>.unmodifiable(projectRefs),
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
