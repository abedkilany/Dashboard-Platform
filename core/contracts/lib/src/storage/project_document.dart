/// JSON-compatible project metadata. Secret material and source rows are forbidden.
final class ProjectDocument {
  ProjectDocument({
    required this.id,
    required this.name,
    required this.schemaVersion,
    required this.revision,
    required this.updatedAt,
    required Map<String, Object?> data,
    this.modelRevision = 0,
    List<ProjectReference> refs = const <ProjectReference>[],
  }) : data = Map<String, Object?>.unmodifiable(data),
       refs = List<ProjectReference>.unmodifiable(refs);

  final String id;
  final String name;
  final int schemaVersion;
  final int revision;
  final DateTime updatedAt;

  /// Monotonic semantic-model revision; kept separate from project revision.
  final int modelRevision;

  /// Typed references to project-owned resources, never credential contents.
  final List<ProjectReference> refs;
  final Map<String, Object?> data;

  int get version => schemaVersion;
}

final class ProjectReference {
  const ProjectReference({required this.kind, required this.id});
  final String kind;
  final String id;
}

final class ProjectWrite {
  const ProjectWrite({
    required this.id,
    required this.name,
    required this.schemaVersion,
    required this.expectedRevision,
    required this.data,
    this.modelRevision = 0,
    this.refs = const <ProjectReference>[],
  });
  final String id;
  final String name;
  final int schemaVersion;

  /// Null means create only; non-null requires optimistic revision match.
  final int? expectedRevision;
  final int modelRevision;
  final List<ProjectReference> refs;
  final Map<String, Object?> data;
}
