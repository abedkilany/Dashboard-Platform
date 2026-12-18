/// In-memory consent proposal scoped to one exact profile generation. Runtime
/// use is disabled until the architect freezes a shared audit hook.
final class SqlServerTlsExceptionConsent {
  const SqlServerTlsExceptionConsent({
    required this.projectId,
    required this.profileId,
    required this.incarnationId,
    required this.profileRevision,
    required this.reason,
    required this.expiresAtUtc,
  });

  final String projectId;
  final String profileId;
  final String incarnationId;
  final int profileRevision;
  final String reason;
  final DateTime expiresAtUtc;
}
