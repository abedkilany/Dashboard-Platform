part of 'permission_policy_repository.dart';

/// A persisted, non-secret required-operation policy for one profile/resource.
final class StoredPermissionPolicy {
  const StoredPermissionPolicy({
    required this.profileId,
    required this.generation,
    required this.scope,
    required this.revision,
  });

  final String profileId;
  final SourceGenerationStamp generation;
  final RequiredScope scope;
  final int revision;
}

final class PermissionPolicyStorageException implements Exception {
  const PermissionPolicyStorageException(this.code);
  final String code;
}
