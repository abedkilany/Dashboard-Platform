import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Observer shape shared with the diagnostics engine. It receives only fixed
/// outcome metadata, never SQL, parameters, provider text or endpoint details.
typedef ObserveProviderQuery = Future<void> Function({
  required Duration elapsed,
  required bool succeeded,
  required OperationContext context,
});

/// Converts provider execution timing into a redacted SafeEvent before it is
/// sent to the injected diagnostics port. No provider-controlled strings cross
/// this boundary.
final class ProviderQueryDiagnostics {
  const ProviderQueryDiagnostics(this.recordSafeEvent);

  final Future<void> Function(SafeEvent event, OperationContext context)
  recordSafeEvent;

  ObserveProviderQuery get observer => observe;

  Future<void> observe({
    required Duration elapsed,
    required bool succeeded,
    required OperationContext context,
  }) async {
    if (elapsed < Duration.zero) return;
    final correlationId = _safeCorrelationId(context.correlationId);
    try {
      await recordSafeEvent(
        SafeEvent(
          schemaVersion: 1,
          fields: <String, Object?>{
            'kind': 'provider_query',
            'correlationId': correlationId,
            'sourceAlias': 'source',
            'elapsedMicros': elapsed.inMicroseconds,
            'outcome': succeeded ? 'success' : 'failed',
          },
        ),
        context,
      );
    } on Object {
      // Diagnostics are observational; a sink outage must not affect query IO.
    }
  }

  static String _safeCorrelationId(String value) =>
      RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
      ).hasMatch(value)
      ? value.toLowerCase()
      : 'redacted';
}
