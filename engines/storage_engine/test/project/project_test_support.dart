import 'package:dashboard_storage_engine/src/project/project_store_adapter.dart';

final class MemoryProjectDatabase implements ProjectDatabase {
  final Map<String, StoredProject> rows = <String, StoredProject>{};

  @override
  Future<T> transaction<T>(Future<T> Function(ProjectTransaction tx) action) async {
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
  Future<void> removeProject(String id) async {
    rows.remove(id);
  }

  @override
  Future<void> replaceProject(StoredProject project) async {
    if (!rows.containsKey(project.id)) throw StateError('missing key');
    rows[project.id] = project;
  }
}
