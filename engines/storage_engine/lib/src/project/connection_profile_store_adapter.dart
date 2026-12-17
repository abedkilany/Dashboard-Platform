import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'project_database.dart';

/// Project-scoped profile persistence. The database stores only endpoint and
/// typed non-secret options plus an opaque vault reference.
final class ConnectionProfileStoreAdapter implements ConnectionProfilePort {
  const ConnectionProfileStoreAdapter(this._database);

  final ProjectDatabase _database;

  @override
  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context,
  ) => _run(
    context,
    (projectId) => _database.transaction((tx) async {
      if (draft.projectId != projectId) {
        throw const StorageException(
          StorageErrorCode.invalidDocument,
          'Profile project does not match the active project scope.',
        );
      }
      if (await tx.findProject(projectId) == null) {
        throw const StorageException(
          StorageErrorCode.notFound,
          'Owning project does not exist.',
        );
      }
      _validate(
        id: draft.id,
        name: draft.name,
        providerId: draft.providerId,
        endpoint: draft.endpoint,
        database: draft.database,
        credential: draft.credential,
        parameters: draft.parameters,
      );
      if (await tx.findProfile(projectId, draft.id) != null) {
        throw const StorageException(
          StorageErrorCode.alreadyExists,
          'Profile ID already exists in this project.',
        );
      }
      if (await tx.findProfileByName(projectId, draft.name) != null) {
        throw const StorageException(
          StorageErrorCode.alreadyExists,
          'Profile name already exists in this project.',
        );
      }
      final profile = ConnectionProfile(
        id: draft.id,
        projectId: projectId,
        name: draft.name.trim(),
        providerId: draft.providerId.trim(),
        endpoint: draft.endpoint,
        credential: draft.credential,
        parameters: draft.parameters,
        revision: 0,
      );
      await tx.insertProfile(profile);
      context.checkActive();
      return profile;
    }),
  );

  @override
  Future<ConnectionProfile> replace(
    ConnectionProfile profile,
    int expectedRevision,
    OperationContext context,
  ) => _run(
    context,
    (projectId) => _database.transaction((tx) async {
      if (profile.projectId != projectId) {
        throw const StorageException(
          StorageErrorCode.invalidDocument,
          'Profile project does not match the active project scope.',
        );
      }
      final existing = await tx.findProfile(projectId, profile.id);
      if (existing == null) {
        throw const StorageException(
          StorageErrorCode.notFound,
          'Profile does not exist in this project.',
        );
      }
      if (existing.revision != expectedRevision ||
          profile.revision != expectedRevision + 1) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Profile revision changed since it was opened.',
        );
      }
      _validate(
        id: profile.id,
        name: profile.name,
        providerId: profile.providerId,
        endpoint: profile.endpoint,
        database: profile.database,
        credential: profile.credential,
        parameters: profile.parameters,
      );
      final duplicate = await tx.findProfileByName(projectId, profile.name);
      if (duplicate != null && duplicate.id != profile.id) {
        throw const StorageException(
          StorageErrorCode.alreadyExists,
          'Profile name already exists in this project.',
        );
      }
      final updated = ConnectionProfile(
        id: profile.id,
        projectId: projectId,
        name: profile.name.trim(),
        providerId: profile.providerId.trim(),
        endpoint: profile.endpoint,
        credential: profile.credential,
        parameters: profile.parameters,
        revision: expectedRevision + 1,
      );
      if (!await tx.replaceProfile(
        updated,
        expectedRevision: expectedRevision,
      )) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Profile revision changed before replacement was committed.',
        );
      }
      context.checkActive();
      return updated;
    }),
  );

  @override
  Future<ConnectionProfile?> getById(String id, OperationContext context) =>
      _run(
        context,
        (projectId) => _database.transaction((tx) async {
          final result = await tx.findProfile(projectId, id);
          if (result != null) {
            _validateStoredScope(result, projectId);
            _validate(
              id: result.id,
              name: result.name,
              providerId: result.providerId,
              endpoint: result.endpoint,
              database: result.database,
              credential: result.credential,
              parameters: result.parameters,
            );
          }
          context.checkActive();
          return result;
        }),
      );

  @override
  Future<List<ConnectionProfile>> list(OperationContext context) => _run(
    context,
    (projectId) => _database.transaction((tx) async {
      final profiles = await tx.allProfiles(projectId);
      for (final profile in profiles) {
        _validateStoredScope(profile, projectId);
        _validate(
          id: profile.id,
          name: profile.name,
          providerId: profile.providerId,
          endpoint: profile.endpoint,
          database: profile.database,
          credential: profile.credential,
          parameters: profile.parameters,
        );
      }
      context.checkActive();
      return List<ConnectionProfile>.unmodifiable(profiles);
    }),
  );

  @override
  Future<void> delete(
    String id,
    int expectedRevision,
    OperationContext context,
  ) => _run(
    context,
    (projectId) => _database.transaction((tx) async {
      final existing = await tx.findProfile(projectId, id);
      if (existing == null) {
        throw const StorageException(
          StorageErrorCode.notFound,
          'Profile does not exist in this project.',
        );
      }
      if (existing.revision != expectedRevision) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Profile revision changed since it was opened.',
        );
      }
      if (!await tx.removeProfile(
        projectId,
        id,
        expectedRevision: expectedRevision,
      )) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Profile revision changed before deletion was committed.',
        );
      }
      context.checkActive();
    }),
  );

  Future<T> _run<T>(
    OperationContext context,
    Future<T> Function(String projectId) action,
  ) async {
    final projectId = context.projectId;
    if (projectId == null || projectId.trim().isEmpty) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'An active project is required for connection profile operations.',
      );
    }
    try {
      context.checkActive();
      return await action(projectId);
    } on OperationCancelled {
      throw const StorageException(
        StorageErrorCode.cancelled,
        'Connection profile operation cancelled.',
      );
    } on OperationDeadlineExceeded {
      throw const StorageException(
        StorageErrorCode.cancelled,
        'Connection profile operation deadline elapsed.',
      );
    }
  }

  void _validate({
    required String id,
    required String name,
    required String providerId,
    required Uri endpoint,
    String? database,
    required CredentialReference? credential,
    required Map<String, ConnectionParameterValue?> parameters,
  }) {
    if (id.trim().isEmpty || name.trim().isEmpty || providerId.trim().isEmpty) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Profile ID, name, and provider are required.',
      );
    }
    if (database != null && database.trim().isEmpty) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Optional database names must be non-empty when present.',
      );
    }
    if (!endpoint.hasAuthority ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Profile endpoint is invalid or contains embedded credentials.',
      );
    }
    if (_hasSensitiveUriQuery(endpoint)) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Profile endpoint must not contain secret query parameters.',
      );
    }
    if (credential != null &&
        (credential.id.trim().isEmpty ||
            credential.providerId.trim().isEmpty)) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Credential reference is incomplete.',
      );
    }
    for (final entry in parameters.entries) {
      if (entry.key.trim().isEmpty || _isSecretName(entry.key)) {
        throw const StorageException(
          StorageErrorCode.invalidDocument,
          'Profile parameter name is invalid or secret-bearing.',
        );
      }
      final value = entry.value;
      if (value case DecimalParameterValue(:final value) when !value.isFinite) {
        throw const StorageException(
          StorageErrorCode.invalidDocument,
          'Decimal profile parameters must be finite.',
        );
      }
      if (value case UriParameterValue(:final value)) {
        if (value.userInfo.isNotEmpty || _hasSensitiveUriQuery(value)) {
          throw const StorageException(
            StorageErrorCode.invalidDocument,
            'URI profile parameters must not contain credentials or secret query parameters.',
          );
        }
      }
    }
  }

  void _validateStoredScope(ConnectionProfile profile, String projectId) {
    if (profile.projectId != projectId) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Stored profile escaped its project scope.',
      );
    }
  }

  bool _hasSensitiveUriQuery(Uri uri) =>
      uri.queryParameters.keys.any(_isSecretName);

  bool _isSecretName(String name) {
    final normalized = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return normalized.contains('password') ||
        normalized.contains('passwd') ||
        normalized.contains('secret') ||
        normalized.contains('token') ||
        normalized.contains('apikey') ||
        normalized.contains('credential');
  }
}
