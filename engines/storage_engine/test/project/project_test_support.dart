import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_storage_engine/src/project/project_database.dart';

final class MemoryProjectDatabase implements ProjectDatabase {
  final Map<String, StoredProject> rows = <String, StoredProject>{};
  final Map<String, ConnectionProfile> profiles = <String, ConnectionProfile>{};

  @override
  Future<T> transaction<T>(
    Future<T> Function(ProjectTransaction tx) action,
  ) async {
    final pending = Map<String, StoredProject>.of(rows);
    final pendingProfiles = Map<String, ConnectionProfile>.of(profiles);
    final result = await action(
      _MemoryProjectTransaction(pending, pendingProfiles),
    );
    rows
      ..clear()
      ..addAll(pending);
    profiles
      ..clear()
      ..addAll(pendingProfiles);
    return result;
  }
}

final class _MemoryProjectTransaction implements ProjectTransaction {
  _MemoryProjectTransaction(this.rows, this.profiles);
  final Map<String, StoredProject> rows;
  final Map<String, ConnectionProfile> profiles;

  @override
  Future<List<StoredProject>> allProjects() async => List.of(rows.values);

  @override
  Future<StoredProject?> findProject(String id) async => rows[id];

  @override
  Future<void> insertProject(StoredProject project) async {
    if (rows.containsKey(project.id)) throw StateError('duplicate key');
    rows[project.id] = project;
  }

  @override
  Future<bool> removeProject(String id, {required int expectedRevision}) async {
    if (rows[id]?.revision != expectedRevision) return false;
    rows.remove(id);
    return true;
  }

  @override
  Future<bool> replaceProject(
    StoredProject project, {
    required int expectedRevision,
  }) async {
    if (!rows.containsKey(project.id)) throw StateError('missing key');
    if (rows[project.id]!.revision != expectedRevision) return false;
    rows[project.id] = project;
    return true;
  }

  @override
  Future<ConnectionProfile?> findProfile(String projectId, String id) async =>
      profiles[_profileKey(projectId, id)];

  @override
  Future<List<ConnectionProfile>> allProfiles(String projectId) async =>
      profiles.values
          .where((profile) => profile.projectId == projectId)
          .toList(growable: false);

  @override
  Future<ConnectionProfile?> findProfileByName(
    String projectId,
    String name,
  ) async {
    final key = name.trim().toLowerCase();
    for (final profile in profiles.values) {
      if (profile.projectId == projectId && profile.name.toLowerCase() == key) {
        return profile;
      }
    }
    return null;
  }

  @override
  Future<void> insertProfile(ConnectionProfile profile) async {
    final key = _profileKey(profile.projectId, profile.id);
    if (profiles.containsKey(key)) throw StateError('duplicate ID');
    profiles[key] = profile;
  }

  @override
  Future<bool> replaceProfile(
    ConnectionProfile profile, {
    required int expectedRevision,
  }) async {
    final key = _profileKey(profile.projectId, profile.id);
    final existing = profiles[key];
    if (existing == null ||
        existing.incarnationId != profile.incarnationId ||
        existing.revision != expectedRevision) {
      return false;
    }
    profiles[key] = profile;
    return true;
  }

  @override
  Future<bool> removeProfile(
    String projectId,
    String id, {
    required String expectedIncarnationId,
    required int expectedRevision,
  }) async {
    final key = _profileKey(projectId, id);
    final existing = profiles[key];
    if (existing == null ||
        existing.incarnationId != expectedIncarnationId ||
        existing.revision != expectedRevision) {
      return false;
    }
    profiles.remove(key);
    return true;
  }

  String _profileKey(String projectId, String id) => '$projectId\u0000$id';
}
