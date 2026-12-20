import 'package:dashboard_diagnostics_engine/src/query/query_diagnostic.dart';
import 'package:test/test.dart';

void main() {
  test('safe event omits SQL and replaces unsafe content', () {
    final event = QueryDiagnostic(
      correlationId: 'c-1-secret-endpoint',
      sourceAlias: 'sales',
      dialect: QueryDialectLabel.sqlite,
      planSummary: 'scan(table) literal=secret-value',
      elapsed: const Duration(milliseconds: 4),
      outcome: QueryOutcomeLabel.success,
      rows: 2,
      bytes: 20,
      cancelled: false,
    ).toSafeEvent();
    final serialized = event.fields.toString();
    expect(serialized, isNot(contains('secret-value')));
    expect(serialized, isNot(contains('sql')));
    expect(serialized, isNot(contains('secret-endpoint')));
    expect(event.fields['correlationId'], 'redacted');
    expect(event.fields['elapsedMicros'], 4000);
  });

  test('records cancellation distinctly', () {
    final event = QueryDiagnostic(
      correlationId: 'c-2',
      sourceAlias: 's',
      dialect: QueryDialectLabel.postgresql,
      planSummary: 'scan',
      elapsed: Duration.zero,
      outcome: QueryOutcomeLabel.cancelled,
      rows: 0,
      bytes: 0,
      cancelled: true,
    ).toSafeEvent();
    expect(event.fields['cancelled'], isTrue);
    expect(event.fields['outcome'], 'cancelled');
  });

  test('only enum labels and opaque correlation IDs reach diagnostics', () {
    final event = QueryDiagnostic(
      correlationId: 'password=secret;host=db.internal',
      sourceAlias: 'customer database',
      dialect: QueryDialectLabel.unknown,
      planSummary: 'scan',
      elapsed: Duration.zero,
      outcome: QueryOutcomeLabel.failed,
      rows: 0,
      bytes: 0,
      cancelled: false,
    ).toSafeEvent();
    final serialized = event.fields.toString();
    expect(serialized, isNot(contains('password')));
    expect(serialized, isNot(contains('db.internal')));
    expect(event.fields['correlationId'], 'redacted');
    expect(event.fields['dialect'], 'unknown');
    expect(event.fields['outcome'], 'failed');
  });

  test(
    'monotonic timer returns a stable nonnegative duration when stopped',
    () {
      final timer = MonotonicQueryTimer();
      final elapsed = timer.stop();
      expect(elapsed, greaterThanOrEqualTo(Duration.zero));
      expect(timer.stop(), elapsed);
    },
  );
}
