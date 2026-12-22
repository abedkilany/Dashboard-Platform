import 'package:dashboard_contracts/dashboard_contracts.dart';

OperationContext permissionTestContext() => OperationContext(
  correlationId: 'permission-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2099),
  projectId: 'project-1',
);

SourceGenerationStamp permissionTestGeneration({int revision = 1}) =>
    SourceGenerationStamp(
      projectId: 'project-1',
      profileId: 'profile-1',
      incarnationId: '00000000000000000000000000000001',
      profileRevision: revision,
      sourceId: 'source-1',
    );

ConnectionProfile permissionTestProfile({int revision = 1}) =>
    ConnectionProfile(
      id: 'profile-1',
      incarnationId: '00000000000000000000000000000001',
      projectId: 'project-1',
      name: 'SQL Server',
      providerId: 'sql-server',
      endpoint: Uri(scheme: 'tcp', host: 'db.example', port: 1433),
      credential: null,
      parameters: const <String, ConnectionParameterValue?>{},
      revision: revision,
    );

ProjectDocument permissionTestProject({
  int revision = 1,
  Map<String, Object?> data = const <String, Object?>{},
}) => ProjectDocument(
  id: 'project-1',
  name: 'Project',
  schemaVersion: 1,
  revision: revision,
  updatedAt: DateTime.utc(2026, 1, 1),
  data: data,
);

final class PermissionTestProfiles implements ConnectionProfilePort {
  final Map<String, ConnectionProfile> items = <String, ConnectionProfile>{};

  @override
  Future<ConnectionProfile?> getById(
    String id,
    OperationContext context,
  ) async => items[id]?.projectId == context.projectId ? items[id] : null;

  @override
  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context,
  ) async => throw UnimplementedError();

  @override
  Future<ConnectionProfile> replace(
    ConnectionProfile profile,
    int expectedRevision,
    OperationContext context,
  ) async => throw UnimplementedError();

  @override
  Future<List<ConnectionProfile>> list(OperationContext context) async => items
      .values
      .where((profile) => profile.projectId == context.projectId)
      .toList();

  @override
  Future<void> delete(
    String id,
    String expectedIncarnationId,
    int expectedRevision,
    OperationContext context,
  ) async => throw UnimplementedError();
}

final class PermissionTestStorage implements StoragePort {
  PermissionTestStorage({this.document});
  ProjectDocument? document;
  bool forceRevisionConflict = false;

  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async => document?.id == id ? document : null;

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) async {
    var current = document;
    if (current == null) {
      throw const StorageException(StorageErrorCode.notFound, '');
    }
    if (forceRevisionConflict) {
      forceRevisionConflict = false;
      current = permissionTestProject(
        revision: current.revision + 1,
        data: current.data,
      );
      document = current;
    }
    if (write.expectedRevision != current.revision) {
      throw const StorageException(StorageErrorCode.revisionConflict, '');
    }
    document = ProjectDocument(
      id: write.id,
      name: write.name,
      schemaVersion: write.schemaVersion,
      revision: current.revision + 1,
      updatedAt: DateTime.utc(2026, 1, 2),
      data: write.data,
      modelRevision: write.modelRevision,
      refs: write.refs,
    );
    return document!;
  }

  @override
  Future<List<ProjectDocument>> listProjects(OperationContext context) async =>
      document == null ? <ProjectDocument>[] : <ProjectDocument>[document!];

  @override
  Future<void> deleteProject(
    String id,
    int expectedRevision,
    OperationContext context,
  ) async => throw UnimplementedError();
}
