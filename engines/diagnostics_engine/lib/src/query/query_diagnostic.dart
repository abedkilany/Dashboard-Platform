import 'package:dashboard_contracts/dashboard_contracts.dart';

enum QueryDialectLabel { sqlite, postgresql, mysql, mariadb, oracle, unknown }

enum QueryOutcomeLabel {
  success,
  timeout,
  cancelled,
  denied,
  failed,
  unsupported,
}

/// Monotonic elapsed-time source for query execution telemetry.
final class MonotonicQueryTimer {
  final Stopwatch _watch = Stopwatch()..start();
  Duration? _stoppedAt;

  Duration stop() {
    final stoppedAt = _stoppedAt;
    if (stoppedAt != null) return stoppedAt;
    _watch.stop();
    return _stoppedAt = _watch.elapsed;
  }
}

/// Safe, bounded query execution record with constrained labels.
final class QueryDiagnostic {
  QueryDiagnostic({
    required this.correlationId,
    required this.sourceAlias,
    required this.dialect,
    required this.planSummary,
    required this.elapsed,
    required this.outcome,
    required this.rows,
    required this.bytes,
    required this.cancelled,
  }) {
    if (elapsed < Duration.zero || rows < 0 || bytes < 0) {
      throw ArgumentError('Invalid query diagnostic.');
    }
  }

  final String correlationId, sourceAlias, planSummary;
  final QueryDialectLabel dialect;
  final QueryOutcomeLabel outcome;
  final Duration elapsed;
  final int rows, bytes;
  final bool cancelled;

  SafeEvent toSafeEvent() => SafeEvent(
    schemaVersion: 1,
    fields: {
      'kind': 'query',
      'correlationId': _opaqueId(correlationId),
      'sourceAlias': 'source',
      'dialect': dialect.name,
      'planSummary': _safePlan(planSummary),
      'elapsedMicros': elapsed.inMicroseconds,
      'outcome': outcome.name,
      'rows': rows,
      'bytes': bytes,
      'cancelled': cancelled,
    },
  );

  static String _opaqueId(String value) {
    // Accept canonical UUIDs only. Other IDs are useful to callers but may
    // contain endpoint/error text, so redact them at the diagnostic boundary.
    return RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
        ).hasMatch(value)
        ? value.toLowerCase()
        : 'redacted';
  }

  static String _safePlan(String value) {
    const allowed = <String>{
      'scan',
      'project',
      'filter',
      'aggregate',
      'sort',
      'limit',
      'parameterized',
      'batch',
    };
    return value
        .toLowerCase()
        .split(RegExp(r'[^a-z]+'))
        .where(allowed.contains)
        .take(16)
        .join(' ');
  }
}
