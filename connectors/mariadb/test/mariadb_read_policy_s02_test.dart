import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../lib/src/mariadb_read_policy.dart';

void main() {
  test('accepts a bounded page within the provider wire limits', () {
    final policy = MariaDbReadPolicy.validate(
      sessionId: 'session-a', planId: 'plan-a', pageLimit: 100,
      maxRows: 1000, maxBytes: 2 * 1024 * 1024, timeoutMs: 30000,
    );
    expect(policy.pageLimit, 100);
    expect(policy.maxBytes, 2 * 1024 * 1024);
  });

  test('rejects zero, negative and excessive limits', () {
    for (final limit in [0, -1, 501]) {
      expect(
        () => MariaDbReadPolicy.validate(
          sessionId: 's', planId: 'p', pageLimit: limit,
          maxRows: 1000, maxBytes: 1, timeoutMs: 1,
        ),
        throwsA(isA<InvalidMariaDbReadPolicy>()),
      );
    }
  });

  test('rejects deadlines outside the 30 second provider ceiling', () {
    expect(
      () => MariaDbReadPolicy.validate(
        sessionId: 's', planId: 'p', pageLimit: 1, maxRows: 1,
        maxBytes: 1, timeoutMs: 30001,
      ),
      throwsA(isA<InvalidMariaDbReadPolicy>()),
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
    expect(MariaDbReadPolicy.validateParameters(values), hasLength(6));
    expect(
      () => MariaDbReadPolicy.validateParameters(<QueryParameter>[
        const QueryParameter(name: 'p1', value: TextValue('SELECT 1')),
        const QueryParameter(name: 'p1', value: TextValue('duplicate')),
      ]),
      throwsA(isA<InvalidMariaDbReadPolicy>()),
    );
    expect(
      () => MariaDbReadPolicy.validateParameters(<QueryParameter>[
        QueryParameter(name: 'binary', value: BinaryValue(<int>[1, 2])),
      ]),
      throwsA(isA<InvalidMariaDbReadPolicy>()),
    );
    expect(
      () => MariaDbReadPolicy.validateParameters(const <QueryParameter>[
        QueryParameter(name: 'decimal', value: DecimalValue('01.2')),
      ]),
      throwsA(isA<InvalidMariaDbReadPolicy>()),
    );
    expect(
      () => MariaDbReadPolicy.validateParameters(<QueryParameter>[
        QueryParameter(name: 'local', value: DateTimeValue(DateTime(2026))),
      ]),
      throwsA(isA<InvalidMariaDbReadPolicy>()),
    );
  });

}
