import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../lib/src/pg_read_policy.dart';

void main() {
  test('accepts bounded single page within execute wire limits', () {
    final policy = PgReadPolicy.validate(
      sessionId: 'session-a',
      planId: 'plan-a',
      pageLimit: 100,
      maxRows: 500,
      maxBytes: 1024 * 1024,
      timeoutMs: 30000,
    );
    expect(policy.pageLimit, 100);
    expect(policy.maxRows, 500);
  });

  test('rejects missing correlation and page fanout beyond effective row budget', () {
    expect(
      () => PgReadPolicy.validate(
        sessionId: '', planId: 'plan-a', pageLimit: 1,
        maxRows: 1, maxBytes: 1, timeoutMs: 1,
      ),
      throwsA(isA<InvalidPgReadPolicy>()),
    );
    expect(
      () => PgReadPolicy.validate(
        sessionId: 'session-a', planId: 'plan-a', pageLimit: 2,
        maxRows: 1, maxBytes: 1, timeoutMs: 1,
      ),
      throwsA(isA<InvalidPgReadPolicy>()),
    );
  });

  test('rejects oversized byte and timeout budgets before provider dispatch', () {
    expect(
      () => PgReadPolicy.validate(
        sessionId: 's', planId: 'p', pageLimit: 1, maxRows: 1,
        maxBytes: 2 * 1024 * 1024 + 1, timeoutMs: 1,
      ),
      throwsA(isA<InvalidPgReadPolicy>()),
    );
    expect(
      () => PgReadPolicy.validate(
        sessionId: 's', planId: 'p', pageLimit: 1, maxRows: 1,
        maxBytes: 1, timeoutMs: 30001,
      ),
      throwsA(isA<InvalidPgReadPolicy>()),
    );
  });

  test('validates typed scalar bindings and rejects unsupported values', () {
    final values = <QueryParameter>[
      const QueryParameter(name: 'p1', value: IntegerValue(7)),
      const QueryParameter(name: 'p2', value: DecimalValue('-12.50')),
      const QueryParameter(name: 'p3', value: TextValue('fixture')),
      QueryParameter(name: 'p4', value: DateTimeValue(DateTime.utc(2026, 1, 1))),
      QueryParameter(name: 'p5', value: DateOnlyValue('2026-01-02')),
      QueryParameter(name: 'p6', value: TimeOnlyValue('12:30:00.123456789')),
    ];
    expect(PgReadPolicy.validateParameters(values), hasLength(6));
    expect(
      () => PgReadPolicy.validateParameters(<QueryParameter>[
        const QueryParameter(name: 'p1', value: TextValue('SELECT 1')),
        const QueryParameter(name: 'p1', value: TextValue('duplicate')),
      ]),
      throwsA(isA<InvalidPgReadPolicy>()),
    );
    expect(
      () => PgReadPolicy.validateParameters(<QueryParameter>[
        QueryParameter(name: 'binary', value: BinaryValue(<int>[1, 2])),
      ]),
      throwsA(isA<InvalidPgReadPolicy>()),
    );
    expect(
      () => PgReadPolicy.validateParameters(const <QueryParameter>[
        QueryParameter(name: 'decimal', value: DecimalValue('01.2')),
      ]),
      throwsA(isA<InvalidPgReadPolicy>()),
    );
    expect(
      () => PgReadPolicy.validateParameters(<QueryParameter>[
        QueryParameter(name: 'local', value: DateTimeValue(DateTime(2026))),
      ]),
      throwsA(isA<InvalidPgReadPolicy>()),
    );
  });

}
