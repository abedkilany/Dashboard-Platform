import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'connection_profile_validator.dart';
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
      validateConnectionProfile(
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
        incarnationId: _newIncarnationId(),
        projectId: projectId,
        name: draft.name.trim(),
        providerId: draft.providerId.trim(),
        endpoint: draft.endpoint,
        database: draft.database,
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
      if (!isValidProfileIncarnationId(profile.incarnationId) ||
          existing.revision != expectedRevision ||
          profile.revision != expectedRevision + 1 ||
          profile.incarnationId != existing.incarnationId) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Profile revision changed since it was opened.',
        );
      }
      validateConnectionProfile(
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
        incarnationId: profile.incarnationId,
        projectId: projectId,
        name: profile.name.trim(),
        providerId: profile.providerId.trim(),
        endpoint: profile.endpoint,
        database: profile.database,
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
            validateStoredProfileScope(result, projectId);
            validateConnectionProfile(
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
        validateStoredProfileScope(profile, projectId);
        validateConnectionProfile(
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
    String expectedIncarnationId,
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
      if (!isValidProfileIncarnationId(expectedIncarnationId) ||
          existing.incarnationId != expectedIncarnationId ||
          existing.revision != expectedRevision) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Profile revision changed since it was opened.',
        );
      }
      if (!await tx.removeProfile(
        projectId,
        id,
        expectedIncarnationId: expectedIncarnationId,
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
}

String _newIncarnationId() {
  final random = Random.secure();
  return List<String>.generate(
    32,
    (_) => random.nextInt(16).toRadixString(16),
    growable: false,
  ).join();
}
