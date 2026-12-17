import 'package:dashboard_contracts/dashboard_contracts.dart';

const projectTableName = 'dashboard_projects';

/// A persisted row in the private project store. It contains project metadata
/// only; source rows, credentials and runtime cache belong elsewhere.
final class StoredProject {
  const StoredProject({
    required this.id,
    required this.name,
    required this.schemaVersion,
    required this.revision,
    required this.updatedAt,
    required this.data,
    this.modelRevision = 0,
    this.refs = const <ProjectReference>[],
  });

  final String id;
  final String name;
  final int schemaVersion;
  final int revision;
  final DateTime updatedAt;
  final Map<String, Object?> data;
  final int modelRevision;
  final List<ProjectReference> refs;

  ProjectDocument toDocument() => ProjectDocument(
    id: id,
    name: name,
    schemaVersion: schemaVersion,
    revision: revision,
    updatedAt: updatedAt,
    data: data,
    modelRevision: modelRevision,
    refs: refs,
  );
}

/// Database transaction contract. Implementations must commit all callback
/// writes atomically and roll back the whole callback if it throws.
abstract interface class ProjectTransaction {
  Future<StoredProject?> findProject(String id);
  Future<List<StoredProject>> allProjects();
  Future<void> insertProject(StoredProject project);
  Future<bool> replaceProject(
    StoredProject project, {
    required int expectedRevision,
  });
  Future<bool> removeProject(String id, {required int expectedRevision});

  Future<ConnectionProfile?> findProfile(String projectId, String id);
  Future<List<ConnectionProfile>> allProfiles(String projectId);
  Future<ConnectionProfile?> findProfileByName(String projectId, String name);
  Future<void> insertProfile(ConnectionProfile profile);

  /// Conditional write: profile.incarnationId and expectedRevision must match.
  Future<bool> replaceProfile(
    ConnectionProfile profile, {
    required int expectedRevision,
  });
  Future<bool> removeProfile(
    String projectId,
    String id, {
    required String expectedIncarnationId,
    required int expectedRevision,
  });
}

abstract interface class ProjectDatabase {
  Future<T> transaction<T>(Future<T> Function(ProjectTransaction tx) action);
}
