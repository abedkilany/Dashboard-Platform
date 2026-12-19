import 'package:dashboard_contracts/dashboard_contracts.dart';

OperationContext planReplayContext() => OperationContext(
  correlationId: 'm-plan-replay',
  projectId: 'project-m',
  modelRevision: 0,
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: 4096,
    timeout: Duration(seconds: 10),
    maxConcurrency: 1,
  ),
);

final class ProjectReplayStorage implements StoragePort {
  final Map<String, ProjectDocument> projects = {
    'project-m': ProjectDocument(
      id: 'project-m',
      name: 'M replay fixture',
      schemaVersion: 1,
      revision: 0,
      updatedAt: DateTime.utc(2030),
      modelRevision: 0,
      data: const {},
    ),
  };

  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async => projects[id];

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) async {
    final current = projects[write.id];
    if (current == null || current.revision != write.expectedRevision) {
      throw StateError('stale project write');
    }
    final saved = ProjectDocument(
      id: write.id,
      name: write.name,
      schemaVersion: write.schemaVersion,
      revision: current.revision + 1,
      updatedAt: DateTime.utc(2030),
      modelRevision: write.modelRevision,
      refs: write.refs,
      data: write.data,
    );
    projects[write.id] = saved;
    return saved;
  }

  @override
  Future<List<ProjectDocument>> listProjects(OperationContext context) async =>
      projects.values.toList();

  @override
  Future<void> deleteProject(
    String id,
    int expectedRevision,
    OperationContext context,
  ) async {
    final current = projects[id];
    if (current == null || current.revision != expectedRevision) {
      throw StateError('stale project delete');
    }
    projects.remove(id);
  }
}
