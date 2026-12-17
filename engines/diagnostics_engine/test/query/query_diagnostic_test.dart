import 'package:dashboard_diagnostics_engine/src/query/query_diagnostic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('safe event omits SQL and replaces unsafe content', () {
    final event = QueryDiagnostic(correlationId: 'c-1', sourceAlias: 'sales',
      dialect: 'sqlite', planSummary: 'scan(table) literal=secret-value',
      elapsed: const Duration(milliseconds: 4), outcome: 'ok', rows: 2,
      bytes: 20, cancelled: false).toSafeEvent();
    final serialized = event.fields.toString();
    expect(serialized, isNot(contains('secret-value')));
    expect(serialized, isNot(contains('sql')));
    expect(event.fields['elapsedMicros'], 4000);
  });

  test('records cancellation distinctly', () {
    final event = QueryDiagnostic(correlationId: 'c-2', sourceAlias: 's',
      dialect: 'pg', planSummary: 'scan', elapsed: Duration.zero,
      outcome: 'cancelled', rows: 0, bytes: 0, cancelled: true).toSafeEvent();
    expect(event.fields['cancelled'], isTrue);
    expect(event.fields['outcome'], 'cancelled');
  });
}
