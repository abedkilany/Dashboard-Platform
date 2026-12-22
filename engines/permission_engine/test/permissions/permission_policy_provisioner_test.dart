import 'package:dashboard_permission_engine/permission_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'denial stops before project policy storage is read or written',
    () async {
      final storage = _Storage();
      final profiles = _Profiles();
      final repository = PermissionPolicyRepository(storage, profiles);
      final provisioner = AuthorizedPermissionPolicyProvisioner(
        repository: repository,
        authorizeWrite: ({
          required profileId,
          required generation,
          required scope,
          required context,
        }) async => false,
      );
      final context = OperationContext(
        correlationId: 'permission-provision-denied',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
        projectId: 'project-1',
        principalId: 'operator-1',
        roleId: 'analyst',
        sourceScope: const ['source-1'],
      );

      await expectLater(
        provisioner.write(
          profileId: 'profile-1',
          generation: const SourceGenerationStamp(
            projectId: 'project-1',
            profileId: 'profile-1',
            incarnationId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            profileRevision: 1,
            sourceId: 'source-1',
          ),
          scope: RequiredScope(
            schemaVersion: 1,
            resource: SecurityResource(kind: 'table', id: 'table-1'),
            operations: ['query.read'],
          ),
          expectedPolicyRevision: null,
          context: context,
        ),
        throwsA(
          isA<PermissionPolicyStorageException>().having(
            (error) => error.code,
            'code',
            'permission.policy_write_denied',
          ),
        ),
      );
      expect(storage.reads, 0);
      expect(storage.writes, 0);
    },
  );
}

final class _Storage implements StoragePort {
  int reads = 0;
  int writes = 0;

  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async {
    reads++;
    return null;
  }

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) async {
    writes++;
    throw StateError('unreachable');
  }

  @override
  Future<List<ProjectDocument>> listProjects(OperationContext context) async =>
      const [];

  @override
  Future<void> deleteProject(
    String id,
    int expectedRevision,
    OperationContext context,
  ) async {}
}

final class _Profiles implements ConnectionProfilePort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
