import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../lib/src/sqlite_query_policy.dart';

void main() {
  test('accepts a bounded read request', () {
    final policy = SqliteQueryPolicy.validate(
      sessionId: 'session-a',
      planId: 'plan-a',
      pageLimit: 100,
      maxRows: 1000,
      maxBytes: 1024 * 1024,
      timeoutMs: 10000,
    );
    expect(policy.maxRows, 1000);
    expect(policy.timeoutMs, 10000);
  });

  test('rejects malformed correlation ids before opening the file', () {
    for (final id in [
      '',
      'bad\u0000id',
      List<String>.filled(129, 'z').join(),
    ]) {
      expect(
        () => SqliteQueryPolicy.validate(
          sessionId: 'session-a',
          planId: id,
          pageLimit: 1,
          maxRows: 1,
          maxBytes: 1,
          timeoutMs: 1,
        ),
        throwsA(isA<InvalidSqliteQueryPolicy>()),
      );
    }
  });

  test('rejects row, byte and timeout overflow', () {
    expect(
      () => SqliteQueryPolicy.validate(
        sessionId: 's',
        planId: 'p',
        pageLimit: 2,
        maxRows: 1,
        maxBytes: 1,
        timeoutMs: 1,
      ),
      throwsA(isA<InvalidSqliteQueryPolicy>()),
    );
    expect(
      () => SqliteQueryPolicy.validate(
        sessionId: 's',
        planId: 'p',
        pageLimit: 1,
        maxRows: 1,
        maxBytes: 2 * 1024 * 1024 + 1,
        timeoutMs: 1,
      ),
      throwsA(isA<InvalidSqliteQueryPolicy>()),
    );
  });

  test('validates typed scalar bindings and rejects unsupported values', () {
    final values = <QueryParameter>[
      const QueryParameter(name: 'p1', value: IntegerValue(7)),
      const QueryParameter(name: 'p2', value: DecimalValue('-12.50')),
      const QueryParameter(name: 'p3', value: TextValue('fixture')),
      QueryParameter(
        name: 'p4',
        value: DateTimeValue(DateTime.utc(2026, 1, 1)),
      ),
      QueryParameter(name: 'p5', value: DateOnlyValue('2026-01-02')),
      QueryParameter(name: 'p6', value: TimeOnlyValue('12:30:00.123456789')),
    ];
    expect(SqliteQueryPolicy.validateParameters(values), hasLength(6));
    expect(
      () => SqliteQueryPolicy.validateParameters(<QueryParameter>[
        const QueryParameter(name: 'p1', value: TextValue('SELECT 1')),
        const QueryParameter(name: 'p1', value: TextValue('duplicate')),
      ]),
      throwsA(isA<InvalidSqliteQueryPolicy>()),
    );
    expect(
      () => SqliteQueryPolicy.validateParameters(<QueryParameter>[
        QueryParameter(name: 'binary', value: BinaryValue(<int>[1, 2])),
      ]),
      throwsA(isA<InvalidSqliteQueryPolicy>()),
    );
    expect(
      () => SqliteQueryPolicy.validateParameters(const <QueryParameter>[
        QueryParameter(name: 'decimal', value: DecimalValue('01.2')),
      ]),
      throwsA(isA<InvalidSqliteQueryPolicy>()),
    );
    expect(
      () => SqliteQueryPolicy.validateParameters(<QueryParameter>[
        QueryParameter(name: 'local', value: DateTimeValue(DateTime(2026))),
      ]),
      throwsA(isA<InvalidSqliteQueryPolicy>()),
    );
  });
}
