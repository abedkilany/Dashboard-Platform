import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Safe, bounded query execution record. It intentionally has no SQL or values.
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
    if (correlationId.isEmpty || elapsed < Duration.zero || rows < 0 || bytes < 0) {
      throw ArgumentError('Invalid query diagnostic.');
    }
  }

  final String correlationId, sourceAlias, dialect, planSummary, outcome;
  final Duration elapsed;
  final int rows, bytes;
  final bool cancelled;

  SafeEvent toSafeEvent() => SafeEvent(schemaVersion: 1, fields: {
    'kind': 'query',
    'correlationId': _safe(correlationId, 128),
    'sourceAlias': 'source',
    'dialect': _safe(dialect, 40),
    'planSummary': _safePlan(planSummary),
    'elapsedMicros': elapsed.inMicroseconds,
    'outcome': _safe(outcome, 64),
    'rows': rows,
    'bytes': bytes,
    'cancelled': cancelled,
  });

  static String _safePlan(String value) {
    const allowed = <String>{'scan', 'project', 'filter', 'aggregate', 'sort',
      'limit', 'parameterized', 'batch'};
    return value.toLowerCase().split(RegExp(r'[^a-z]+'))
        .where(allowed.contains).take(16).join(' ');
  }

  static String _safe(String value, int maxLength) {
    // Keep only conservative diagnostic label characters; never pass SQL text.
    final cleaned = value.replaceAll(RegExp(r'[^A-Za-z0-9 _.,:/()-]'), '?');
    return cleaned.length <= maxLength ? cleaned : cleaned.substring(0, maxLength);
  }
}
