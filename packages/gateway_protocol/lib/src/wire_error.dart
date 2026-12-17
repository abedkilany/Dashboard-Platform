final class WireError {
  const WireError({
    required this.code,
    required this.safeMessage,
    required this.correlationId,
    this.retryable = false,
  });
  final String code;
  final String safeMessage;
  final String correlationId;
  final bool retryable;
}
