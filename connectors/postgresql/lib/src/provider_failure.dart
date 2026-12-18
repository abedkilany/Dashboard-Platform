/// Stable, redacted failure vocabulary for a future PostgreSQL host adapter.
/// Driver exceptions must be classified before crossing the host boundary.
enum ProviderFailureKind {
  authentication,
  tlsCertificate,
  network,
  timeout,
  cancelled,
  deadlineExceeded,
  permissionDenied,
  unsupportedCapability,
  invalidPlan,
  resourceLimit,
  providerFault,
}

final class ProviderFailure {
  const ProviderFailure(this.kind, {this.retryable = false});

  final ProviderFailureKind kind;
  final bool retryable;

  /// Stable code is safe for diagnostics; never include driver text or SQL.
  String get code => 'postgresql.${kind.name}';
}
