import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Carries the old/new revision so consumers can invalidate source-bound work.
final class ProfileReplacement {
  const ProfileReplacement({required this.previous, required this.current});
  final ConnectionProfile previous;
  final ConnectionProfile current;

  /// Every accepted replacement advances the profile revision, so old sessions
  /// and derived results must be discarded even for a display-only edit.
  bool get requiresInvalidation => previous.revision != current.revision;
}
