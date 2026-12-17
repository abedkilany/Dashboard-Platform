/// JSON-compatible project metadata. Secret material and source rows are forbidden.
final class ProjectDocument {
  ProjectDocument({
    required this.id,
    required this.name,
    required this.schemaVersion,
    required this.revision,
    required this.updatedAt,
    required Map<String, Object?> data,
  }) : data = Map<String, Object?>.unmodifiable(data);

  final String id;
  final String name;
  final int schemaVersion;
  final int revision;
  final DateTime updatedAt;
  final Map<String, Object?> data;
}

final class ProjectWrite {
  const ProjectWrite({
    required this.id,
    required this.name,
    required this.schemaVersion,
    required this.expectedRevision,
    required this.data,
  });
  final String id;
  final String name;
  final int schemaVersion;

  /// Null means create only; non-null requires optimistic revision match.
  final int? expectedRevision;
  final Map<String, Object?> data;
}
