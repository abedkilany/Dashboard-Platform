import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/permission_policy_repository.dart';
import 'permission_storage_test_support.dart';

void main() {
  final scope = RequiredScope(
    schemaVersion: 1,
    resource: const SecurityResource(kind: 'source', id: 'source-1'),
    operations: const <String>['catalog.read'],
  );
  final profiles = PermissionTestProfiles()
    ..items['profile-1'] = permissionTestProfile();

  test('rejects a stale policy revision without overwriting it', () async {
    final storage = PermissionTestStorage(
      document: permissionTestProject(revision: 2),
    );
    final repository = PermissionPolicyRepository(storage, profiles);
    await repository.write(
      profileId: 'profile-1',
      generation: permissionTestGeneration(),
      scope: scope,
      expectedPolicyRevision: null,
      context: permissionTestContext(),
    );

    await expectLater(
      repository.write(
        profileId: 'profile-1',
        generation: permissionTestGeneration(),
        scope: scope,
        expectedPolicyRevision: 0,
        context: permissionTestContext(),
      ),
      throwsA(
        isA<PermissionPolicyStorageException>().having(
          (error) => error.code,
          'code',
          'permission.policy_revision_conflict',
        ),
      ),
    );
    expect(storage.document?.revision, 3);
  });

  test('reports project CAS conflict without blind retry', () async {
    final storage = PermissionTestStorage(
      document: permissionTestProject(revision: 4),
    )..forceRevisionConflict = true;
    final repository = PermissionPolicyRepository(storage, profiles);

    await expectLater(
      repository.write(
        profileId: 'profile-1',
        generation: permissionTestGeneration(),
        scope: scope,
        expectedPolicyRevision: null,
        context: permissionTestContext(),
      ),
      throwsA(
        isA<PermissionPolicyStorageException>().having(
          (error) => error.code,
          'code',
          'permission.project_revision_conflict',
        ),
      ),
    );
  });
}
