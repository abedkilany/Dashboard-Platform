import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Carries the old/new revision so consumers can invalidate source-bound work.
final class ProfileReplacement {
  const ProfileReplacement({required this.previous, required this.current});
  final ConnectionProfile previous;
  final ConnectionProfile current;

  bool get requiresInvalidation =>
      previous.providerId != current.providerId ||
      previous.endpoint != current.endpoint ||
      previous.credential?.id != current.credential?.id ||
      previous.parameters.toString() != current.parameters.toString();
}
