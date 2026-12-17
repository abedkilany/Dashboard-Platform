import '../operation/operation_context.dart';
import 'project_document.dart';

/// Transactional project metadata storage. Must never persist credentials or source rows.
abstract interface class StoragePort {
  Future<ProjectDocument?> readProject(String id, OperationContext context);
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  );
  Future<List<ProjectDocument>> listProjects(OperationContext context);
  Future<void> deleteProject(
    String id,
    int expectedRevision,
    OperationContext context,
  );
}
