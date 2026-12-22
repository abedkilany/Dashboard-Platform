import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/permission_policy_repository.dart';
import 'permission_storage_test_support.dart';

void main() {
  final generation = permissionTestGeneration();
  final scope = RequiredScope(
    schemaVersion: 1,
    resource: const SecurityResource(kind: 'source', id: 'source-1'),
    operations: const <String>['catalog.read', 'preview.read'],
  );

  test(
    'persists/reopens scoped policy and preserves unrelated project data',
    () async {
      final storage = PermissionTestStorage(
        document: permissionTestProject(
          revision: 4,
          data: <String, Object?>{
            'dashboard': <String, Object?>{'name': 'Sales'},
          },
        ),
      );
      final profiles = PermissionTestProfiles()
        ..items['profile-1'] = permissionTestProfile();
      final repository = PermissionPolicyRepository(storage, profiles);

      final saved = await repository.write(
        profileId: 'profile-1',
        generation: generation,
        scope: scope,
        expectedPolicyRevision: null,
        context: permissionTestContext(),
      );
      final reopened = await repository.read(
        profileId: 'profile-1',
        resource: scope.resource,
        context: permissionTestContext(),
      );

      expect(saved.revision, 1);
      expect(reopened?.revision, 1);
      expect(reopened?.scope.operations, scope.operations);
      expect(reopened?.generation, generation);
      expect(storage.document?.data['dashboard'], <String, Object?>{
        'name': 'Sales',
      });
      expect(storage.document?.revision, 5);
    },
  );

  test('rejects unknown policy schema and invalid scope', () async {
    final storage = PermissionTestStorage(
      document: permissionTestProject(
        data: <String, Object?>{
          'security.permissionPolicies': <String, Object?>{
            'schemaVersion': 99,
            'items': <Object?>[],
          },
        },
      ),
    );
    final profiles = PermissionTestProfiles()
      ..items['profile-1'] = permissionTestProfile();
    final repository = PermissionPolicyRepository(storage, profiles);

    await expectLater(
      repository.read(
        profileId: 'profile-1',
        resource: scope.resource,
        context: permissionTestContext(),
      ),
      throwsA(isA<PermissionPolicyStorageException>()),
    );
    await expectLater(
      repository.write(
        profileId: 'profile-1',
        generation: generation,
        scope: RequiredScope(
          schemaVersion: 1,
          resource: scope.resource,
          operations: const <String>['SELECT * FROM users'],
        ),
        expectedPolicyRevision: null,
        context: permissionTestContext(),
      ),
      throwsA(isA<PermissionPolicyStorageException>()),
    );
  });

  test('rejects a policy bound to a stale profile generation', () async {
    final storage = PermissionTestStorage(
      document: permissionTestProject(revision: 4),
    );
    final profiles = PermissionTestProfiles()
      ..items['profile-1'] = permissionTestProfile(revision: 2);
    final repository = PermissionPolicyRepository(storage, profiles);

    await expectLater(
      repository.write(
        profileId: 'profile-1',
        generation: generation,
        scope: scope,
        expectedPolicyRevision: null,
        context: permissionTestContext(),
      ),
      throwsA(isA<PermissionPolicyStorageException>()),
    );
    expect(storage.document?.revision, 4);
  });
}
