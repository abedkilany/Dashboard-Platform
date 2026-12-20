part of 'permission_policy_repository.dart';

const _policyDocumentKey = 'security.permissionPolicies';
const _policyDocumentVersion = 1;

String _requireProject(OperationContext context) {
  final project = context.projectId;
  if (project == null || project.trim().isEmpty) {
    throw const PermissionPolicyStorageException(
      'permission.project_scope_required',
    );
  }
  return project;
}

List<Map<String, Object?>> _readPolicyItems(Map<String, Object?> data) {
  final value = data[_policyDocumentKey];
  if (!data.containsKey(_policyDocumentKey)) {
    return const <Map<String, Object?>>[];
  }
  if (value is! Map<Object?, Object?> ||
      value['schemaVersion'] != _policyDocumentVersion ||
      value['items'] is! List<Object?>) {
    throw const PermissionPolicyStorageException(
      'permission.policy_schema_unknown',
    );
  }
  final items = <Map<String, Object?>>[];
  for (final raw in value['items']! as List<Object?>) {
    if (raw is! Map<Object?, Object?>) {
      throw const PermissionPolicyStorageException(
        'permission.policy_record_invalid',
      );
    }
    items.add(
      raw.map((key, value) {
        if (key is! String) {
          throw const PermissionPolicyStorageException(
            'permission.policy_record_invalid',
          );
        }
        return MapEntry<String, Object?>(key, value);
      }),
    );
  }
  return items;
}

StoredPermissionPolicy _decodePolicy(
  Map<String, Object?> item,
  String projectId,
) {
  try {
    if (item['schemaVersion'] != 1 ||
        item['profileId'] is! String ||
        item['resourceKind'] is! String ||
        item['resourceId'] is! String ||
        item['operations'] is! List<Object?> ||
        item['sourceId'] is! String ||
        item['incarnationId'] is! String ||
        item['profileRevision'] is! int ||
        item['policyRevision'] is! int) {
      throw const PermissionPolicyStorageException(
        'permission.policy_record_invalid',
      );
    }
    final operations = (item['operations']! as List<Object?>)
        .map((value) {
          if (value is! String) {
            throw const PermissionPolicyStorageException(
              'permission.policy_record_invalid',
            );
          }
          return value;
        })
        .toList(growable: false);
    final generation = SourceGenerationStamp(
      projectId: projectId,
      profileId: item['profileId']! as String,
      incarnationId: item['incarnationId']! as String,
      profileRevision: item['profileRevision']! as int,
      sourceId: item['sourceId']! as String,
    );
    final scope = RequiredScope(
      schemaVersion: 1,
      resource: SecurityResource(
        kind: item['resourceKind']! as String,
        id: item['resourceId']! as String,
      ),
      operations: operations,
    );
    _validatePolicy(generation.profileId, generation, scope, projectId);
    return StoredPermissionPolicy(
      profileId: generation.profileId,
      generation: generation,
      scope: scope,
      revision: _policyRevision(item['policyRevision']),
    );
  } on PermissionPolicyStorageException {
    rethrow;
  } catch (_) {
    throw const PermissionPolicyStorageException(
      'permission.policy_record_invalid',
    );
  }
}

Map<String, Object?> _encodePolicy(StoredPermissionPolicy policy) =>
    <String, Object?>{
      'schemaVersion': 1,
      'profileId': policy.profileId,
      'resourceKind': policy.scope.resource.kind,
      'resourceId': policy.scope.resource.id,
      'operations': List<String>.of(policy.scope.operations),
      'sourceId': policy.generation.sourceId,
      'incarnationId': policy.generation.incarnationId,
      'profileRevision': policy.generation.profileRevision,
      'policyRevision': policy.revision,
    };

void _validatePolicy(
  String profileId,
  SourceGenerationStamp generation,
  RequiredScope scope,
  String projectId,
) {
  if (profileId.isEmpty ||
      generation.projectId != projectId ||
      generation.profileId != profileId ||
      !isValidProfileIncarnationId(generation.incarnationId) ||
      generation.profileRevision < 1 ||
      generation.sourceId == null ||
      generation.sourceId!.isEmpty ||
      scope.schemaVersion != 1 ||
      scope.resource.kind.trim().isEmpty ||
      scope.resource.id.trim().isEmpty ||
      scope.operations.isEmpty ||
      scope.operations.any(
        (operation) =>
            !RegExp(r'^[a-z][a-z0-9_.:-]{0,63}$').hasMatch(operation),
      ) ||
      scope.operations.toSet().length != scope.operations.length) {
    throw const PermissionPolicyStorageException('permission.policy_invalid');
  }
}

int _policyRevision(Object? value) {
  if (value is! int || value < 1) {
    throw const PermissionPolicyStorageException(
      'permission.policy_record_invalid',
    );
  }
  return value;
}
