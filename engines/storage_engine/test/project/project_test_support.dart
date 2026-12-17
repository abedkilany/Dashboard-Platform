import 'package:dashboard_storage_engine/src/project/project_store_adapter.dart';

final class MemoryProjectDatabase implements ProjectDatabase {
  final Map<String, StoredProject> rows = <String, StoredProject>{};

  @override
  Future<T> transaction<T>(
    Future<T> Function(ProjectTransaction tx) action,
  ) async {
    final pending = Map<String, StoredProject>.of(rows);
    final result = await action(_MemoryProjectTransaction(pending));
    rows
      ..clear()
      ..addAll(pending);
    return result;
  }
}

final class _MemoryProjectTransaction implements ProjectTransaction {
  _MemoryProjectTransaction(this.rows);
  final Map<String, StoredProject> rows;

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
}
