import '../operation/operation_context.dart';
import '../profiles/connection_profile.dart';
import 'credential_reference.dart';

/// Identity of state derived from one project-scoped connection profile.
///
/// Consumers must reject sessions, bindings, results and cache entries whose
/// stamp does not match the profile's current incarnation and revision. The
/// optional source id is populated only after a provider source is resolved.
final class SourceGenerationStamp {
  const SourceGenerationStamp({
    required this.projectId,
    required this.profileId,
    required this.incarnationId,
    required this.profileRevision,
    this.sourceId,
  });

  final String projectId;
  final String profileId;

  /// Empty means unknown and must fail closed at authorization boundaries.
  final String incarnationId;
  final String? sourceId;
  final int profileRevision;

  @override
  bool operator ==(Object other) =>
      other is SourceGenerationStamp &&
      other.projectId == projectId &&
      other.profileId == profileId &&
      other.incarnationId == incarnationId &&
      other.sourceId == sourceId &&
      other.profileRevision == profileRevision;

  @override
  int get hashCode => Object.hash(
    projectId,
    profileId,
    incarnationId,
    sourceId,
    profileRevision,
  );
}

enum SourceInvalidationReason { profileReplaced, credentialRevoked }

/// A generation transition emitted after replacement/revocation is persisted.
///
/// This event advances one profile incarnation's optimistic revision. Deleting
/// and recreating a profile starts a distinct incarnation; it is not represented
/// as a same-incarnation revision transition. Consumers must compare against an
/// authoritative current profile generation so stale work is rejected even
/// when deletion cleanup or prior invalidation failed.
///
/// Credential references are opaque identifiers only; secret material is never
/// part of an invalidation event.
final class SourceInvalidationRequest {
  SourceInvalidationRequest({
    required this.previous,
    required this.current,
    required this.reason,
    this.previousCredential,
    this.currentCredential,
  }) {
    if (previous.projectId != current.projectId ||
        previous.profileId != current.profileId ||
        !isValidProfileIncarnationId(previous.incarnationId) ||
        previous.incarnationId != current.incarnationId ||
        previous.profileRevision >= current.profileRevision) {
      throw ArgumentError('Invalid source generation transition.');
    }
  }

  final SourceGenerationStamp previous;
  final SourceGenerationStamp current;
  final SourceInvalidationReason reason;
  final CredentialReference? previousCredential;
  final CredentialReference? currentCredential;
}

/// D01 seam for revoking state tied to a prior profile generation.
abstract interface class SourceInvalidationPort {
  Future<void> invalidate(
    SourceInvalidationRequest request,
    OperationContext context,
  );
}

/// Project-local owner of an opaque credential reference.
final class CredentialOwner {
  const CredentialOwner({
    required this.projectId,
    required this.profileId,
    required this.incarnationId,
    required this.profileRevision,
    this.sourceId,
  });

  final String projectId;
  final String profileId;

  /// Empty means unknown and cannot authorize revocation or cleanup.
  final String incarnationId;
  final String? sourceId;
  final int profileRevision;

  SourceGenerationStamp get generation => SourceGenerationStamp(
    projectId: projectId,
    profileId: profileId,
    incarnationId: incarnationId,
    sourceId: sourceId,
    profileRevision: profileRevision,
  );
}

/// Resolves and revokes profile ownership before a vault entry is removed.
///
/// Implementations must require `context.projectId`, limit resolution to that
/// project, compare incarnation and revision when revoking, clear only the exact
/// matching reference, and persist a strictly newer profile revision. Returning
/// an empty owner list is not evidence that deletion is safe; callers must fail
/// closed and retain the vault entry.
abstract interface class CredentialOwnerResolver {
  Future<List<CredentialOwner>> resolveOwners(
    CredentialReference reference,
    OperationContext context,
  );

  Future<CredentialOwner> revoke(
    CredentialOwner owner,
    CredentialReference reference,
    OperationContext context,
  );
}
