import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'permission_policy_repository.dart';

typedef AuthorizeProjectPermissionPolicyWrite = Future<bool> Function({
  required String profileId,
  required SourceGenerationStamp generation,
  required RequiredScope scope,
  required OperationContext context,
});

/// Persists project grants only after the current authenticated host explicitly
/// authorizes a scoped write. PermissionPolicyRepository remains the CAS layer.
final class AuthorizedPermissionPolicyProvisioner {
  const AuthorizedPermissionPolicyProvisioner({
    required this.repository,
    required this.authorizeWrite,
  });

  final PermissionPolicyRepository repository;
  final AuthorizeProjectPermissionPolicyWrite authorizeWrite;

  Future<StoredPermissionPolicy> write({
    required String profileId,
    required SourceGenerationStamp generation,
    required RequiredScope scope,
    required int? expectedPolicyRevision,
    required OperationContext context,
  }) async {
    context.checkActive();
    if (profileId.isEmpty ||
        generation.projectId != context.projectId ||
        generation.profileId != profileId ||
        generation.sourceId == null ||
        !context.sourceScope.contains(generation.sourceId) ||
        context.principalId?.isNotEmpty != true ||
        context.roleId?.isNotEmpty != true) {
      throw const PermissionPolicyStorageException(
        'permission.policy_write_denied',
      );
    }
    bool authorized;
    try {
      authorized = await authorizeWrite(
        profileId: profileId,
        generation: generation,
        scope: scope,
        context: context,
      );
    } on Object {
      authorized = false;
    }
    context.checkActive();
    if (!authorized) {
      throw const PermissionPolicyStorageException(
        'permission.policy_write_denied',
      );
    }
    return repository.write(
      profileId: profileId,
      generation: generation,
      scope: scope,
      expectedPolicyRevision: expectedPolicyRevision,
      context: context,
    );
  }
}
