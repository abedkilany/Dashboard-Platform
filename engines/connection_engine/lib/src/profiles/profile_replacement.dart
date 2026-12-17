import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Carries the old/new revision so consumers can invalidate source-bound work.
final class ProfileReplacement {
  const ProfileReplacement({required this.previous, required this.current});
  final ConnectionProfile previous;
  final ConnectionProfile current;

  /// Every accepted replacement advances the profile revision, so old sessions
  /// and derived results must be discarded even for a display-only edit.
  bool get requiresInvalidation => previous.revision != current.revision;

  SourceInvalidationRequest toRequest() => SourceInvalidationRequest(
    previous: SourceGenerationStamp(
      projectId: previous.projectId,
      profileId: previous.id,
      incarnationId: previous.incarnationId,
      profileRevision: previous.revision,
    ),
    current: SourceGenerationStamp(
      projectId: current.projectId,
      profileId: current.id,
      incarnationId: current.incarnationId,
      profileRevision: current.revision,
    ),
    reason: SourceInvalidationReason.profileReplaced,
    previousCredential: previous.credential,
    currentCredential: current.credential,
  );
}
