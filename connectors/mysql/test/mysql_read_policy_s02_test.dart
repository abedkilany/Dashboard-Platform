import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../lib/src/mysql_read_policy.dart';

void main() {
  test('accepts bounded page request and keeps provider limits explicit', () {
    final policy = MySqlReadPolicy.validate(
      sessionId: 'session-a', planId: 'plan-a', pageLimit: 250,
      maxRows: 500, maxBytes: 1024 * 1024, timeoutMs: 30000,
    );
    expect(policy.maxRows, 500);
    expect(policy.timeoutMs, 30000);
  });

  test('rejects empty, nul-containing and oversized identifiers', () {
    for (final id in ['', 'a\u0000b', List<String>.filled(129, 'x').join()]) {
      expect(
        () => MySqlReadPolicy.validate(
          sessionId: id, planId: 'plan-a', pageLimit: 1,
          maxRows: 1, maxBytes: 1, timeoutMs: 1,
        ),
        throwsA(isA<InvalidMySqlReadPolicy>()),
      );
    }
  });

  test('rejects provider page limits exceeding rows or shared bounds', () {
    expect(
      () => MySqlReadPolicy.validate(
        sessionId: 's', planId: 'p', pageLimit: 501, maxRows: 1000,
        maxBytes: 1, timeoutMs: 1,
      ),
      throwsA(isA<InvalidMySqlReadPolicy>()),
    );
    expect(
      () => MySqlReadPolicy.validate(
        sessionId: 's', planId: 'p', pageLimit: 2, maxRows: 1,
        maxBytes: 1, timeoutMs: 1,
      ),
      throwsA(isA<InvalidMySqlReadPolicy>()),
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
    expect(MySqlReadPolicy.validateParameters(values), hasLength(6));
    expect(
      () => MySqlReadPolicy.validateParameters(<QueryParameter>[
        const QueryParameter(name: 'p1', value: TextValue('SELECT 1')),
        const QueryParameter(name: 'p1', value: TextValue('duplicate')),
      ]),
      throwsA(isA<InvalidMySqlReadPolicy>()),
    );
    expect(
      () => MySqlReadPolicy.validateParameters(<QueryParameter>[
        QueryParameter(name: 'binary', value: BinaryValue(<int>[1, 2])),
      ]),
      throwsA(isA<InvalidMySqlReadPolicy>()),
    );
    expect(
      () => MySqlReadPolicy.validateParameters(const <QueryParameter>[
        QueryParameter(name: 'decimal', value: DecimalValue('01.2')),
      ]),
      throwsA(isA<InvalidMySqlReadPolicy>()),
    );
    expect(
      () => MySqlReadPolicy.validateParameters(<QueryParameter>[
        QueryParameter(name: 'local', value: DateTimeValue(DateTime(2026))),
      ]),
      throwsA(isA<InvalidMySqlReadPolicy>()),
    );
  });

}
