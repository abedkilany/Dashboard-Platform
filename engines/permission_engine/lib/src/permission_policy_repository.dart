import 'package:dashboard_contracts/dashboard_contracts.dart';

part 'permission_policy_codec.dart';
part 'permission_policy_types.dart';

/// Project-document-backed policy store using optimistic revision checks.
final class PermissionPolicyRepository {
  const PermissionPolicyRepository(this._storage, this._profiles);

  final StoragePort _storage;
  final ConnectionProfilePort _profiles;

  Future<StoredPermissionPolicy?> read({
    required String profileId,
    required SecurityResource resource,
    required OperationContext context,
  }) async {
    final projectId = _requireProject(context);
    try {
      context.checkActive();
      final document = await _storage.readProject(projectId, context);
      context.checkActive();
      if (document == null) return null;
      if (document.schemaVersion != 1) {
        throw const PermissionPolicyStorageException(
          'permission.project_schema_unknown',
        );
      }
      final matches = _readPolicyItems(document.data)
          .where(
            (item) =>
                item['profileId'] == profileId &&
                item['resourceKind'] == resource.kind &&
                item['resourceId'] == resource.id,
          )
          .toList();
      if (matches.isEmpty) return null;
      if (matches.length != 1) {
        throw const PermissionPolicyStorageException(
          'permission.policy_ambiguous',
        );
      }
      final policy = _decodePolicy(matches.single, projectId);
      if (policy.profileId != profileId ||
          !await _isCurrentGeneration(profileId, policy.generation, context)) {
        throw const PermissionPolicyStorageException(
          'permission.policy_generation_stale',
        );
      }
      return policy;
    } on PermissionPolicyStorageException {
      rethrow;
    } on StorageException catch (error) {
      throw PermissionPolicyStorageException(
        'permission.storage_${error.code.name}',
      );
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } catch (_) {
      throw const PermissionPolicyStorageException(
        'permission.storage_unavailable',
      );
    }
  }

  /// Null expected revision means create-only; replacement names the exact
  /// policy revision as well as the project document revision.
  Future<StoredPermissionPolicy> write({
    required String profileId,
    required SourceGenerationStamp generation,
    required RequiredScope scope,
    required int? expectedPolicyRevision,
    required OperationContext context,
  }) async {
    final projectId = _requireProject(context);
    _validatePolicy(profileId, generation, scope, projectId);
    try {
      context.checkActive();
      final document = await _storage.readProject(projectId, context);
      context.checkActive();
      if (document == null) {
        throw const PermissionPolicyStorageException(
          'permission.project_missing',
        );
      }
      if (document.schemaVersion != 1) {
        throw const PermissionPolicyStorageException(
          'permission.project_schema_unknown',
        );
      }
      final items = _readPolicyItems(document.data)
          .map((item) => Map<String, Object?>.from(item))
          .toList();
      final matches = <int>[];
      for (var index = 0; index < items.length; index++) {
        final item = items[index];
        if (item['profileId'] == profileId &&
            item['resourceKind'] == scope.resource.kind &&
            item['resourceId'] == scope.resource.id) {
          matches.add(index);
        }
      }
      if (matches.length > 1) {
        throw const PermissionPolicyStorageException(
          'permission.policy_ambiguous',
        );
      }
      final currentRevision = matches.isEmpty
          ? null
          : _policyRevision(items[matches.single]['policyRevision']);
      if (currentRevision != expectedPolicyRevision) {
        throw const PermissionPolicyStorageException(
          'permission.policy_revision_conflict',
        );
      }
      final policy = StoredPermissionPolicy(
        profileId: profileId,
        generation: generation,
        scope: scope,
        revision: (currentRevision ?? 0) + 1,
      );
      if (matches.isEmpty) {
        items.add(_encodePolicy(policy));
      } else {
        items[matches.single] = _encodePolicy(policy);
      }
      final data = Map<String, Object?>.from(document.data)
        ..[_policyDocumentKey] = <String, Object?>{
          'schemaVersion': _policyDocumentVersion,
          'items': items,
        };

      context.checkActive();
      if (!await _isCurrentGeneration(profileId, generation, context)) {
        throw const PermissionPolicyStorageException(
          'permission.policy_generation_stale',
        );
      }
      await _storage.saveProject(
        ProjectWrite(
          id: document.id,
          name: document.name,
          schemaVersion: document.schemaVersion,
          expectedRevision: document.revision,
          data: data,
          modelRevision: document.modelRevision,
          refs: document.refs,
        ),
        context,
      );
      context.checkActive();
      if (!await _isCurrentGeneration(profileId, generation, context)) {
        throw const PermissionPolicyStorageException(
          'permission.policy_generation_changed_during_write',
        );
      }
      return policy;
    } on PermissionPolicyStorageException {
      rethrow;
    } on StorageException catch (error) {
      final code = error.code == StorageErrorCode.revisionConflict
          ? 'permission.project_revision_conflict'
          : 'permission.storage_${error.code.name}';
      throw PermissionPolicyStorageException(code);
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } catch (_) {
      throw const PermissionPolicyStorageException(
        'permission.storage_unavailable',
      );
    }
  }

  Future<bool> _isCurrentGeneration(
    String profileId,
    SourceGenerationStamp expected,
    OperationContext context,
  ) async {
    try {
      if (context.projectId != expected.projectId ||
          expected.profileId != profileId ||
          expected.sourceId == null ||
          expected.sourceId!.isEmpty ||
          !isValidProfileIncarnationId(expected.incarnationId)) {
        return false;
      }
      context.checkActive();
      final profile = await _profiles.getById(profileId, context);
      context.checkActive();
      return profile != null &&
          profile.projectId == expected.projectId &&
          profile.id == profileId &&
          profile.incarnationId == expected.incarnationId &&
          profile.revision == expected.profileRevision;
    } catch (_) {
      return false;
    }
  }
}
