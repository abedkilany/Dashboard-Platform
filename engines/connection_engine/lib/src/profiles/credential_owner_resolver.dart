import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'profile_lifecycle_service.dart';

/// Resolves credential ownership only within the active project scope.
final class ConnectionProfileCredentialOwnerResolver
    implements CredentialOwnerResolver {
  const ConnectionProfileCredentialOwnerResolver(this.profiles);

  final ConnectionProfilePort profiles;

  @override
  Future<List<CredentialOwner>> resolveOwners(
    CredentialReference reference,
    OperationContext context,
  ) async {
    final projectId = context.projectId;
    if (projectId == null || projectId.isEmpty) {
      throw const ProfileProjectScopeException();
    }
    context.checkActive();
    final matching = await profiles.list(context);
    context.checkActive();
    return List<CredentialOwner>.unmodifiable(
      matching
          .where(
            (profile) =>
                profile.projectId == projectId &&
                _sameReference(profile.credential, reference),
          )
          .map(
            (profile) => CredentialOwner(
              projectId: profile.projectId,
              profileId: profile.id,
              incarnationId: profile.incarnationId,
              profileRevision: profile.revision,
            ),
          ),
    );
  }

  @override
  Future<CredentialOwner> revoke(
    CredentialOwner owner,
    CredentialReference reference,
    OperationContext context,
  ) async {
    context.checkActive();
    if (context.projectId == null ||
        context.projectId != owner.projectId ||
        owner.projectId.isEmpty) {
      throw const ProfileProjectScopeException();
    }
    final current = await profiles.getById(owner.profileId, context);
    context.checkActive();
    if (current == null ||
        current.projectId != owner.projectId ||
        current.revision != owner.profileRevision ||
        current.incarnationId != owner.incarnationId ||
        !_sameReference(current.credential, reference)) {
      throw const ProfileCredentialOwnerChangedException();
    }
    final updated = ConnectionProfile(
      id: current.id,
      incarnationId: current.incarnationId,
      projectId: current.projectId,
      name: current.name,
      providerId: current.providerId,
      endpoint: current.endpoint,
      database: current.database,
      credential: null,
      parameters: current.parameters,
      revision: current.revision + 1,
    );
    final persisted = await profiles.replace(
      updated,
      current.revision,
      context,
    );
    // Once the revocation is persisted, return its new generation even if the
    // caller's token was cancelled during the write. The caller must still
    // invalidate the prior generation before considering vault deletion.
    return CredentialOwner(
      projectId: persisted.projectId,
      profileId: persisted.id,
      incarnationId: persisted.incarnationId,
      profileRevision: persisted.revision,
    );
  }

  bool _sameReference(
    CredentialReference? actual,
    CredentialReference expected,
  ) =>
      actual != null &&
      actual.id == expected.id &&
      actual.providerId == expected.providerId;
}

final class ProfileCredentialOwnerChangedException implements Exception {
  const ProfileCredentialOwnerChangedException();
  @override
  String toString() => 'Credential owner changed before revocation.';
}
