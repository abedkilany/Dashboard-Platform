import 'package:test/test.dart';

import '../lib/src/sqlite_read_only_policy.dart';

void main() {
  group('SqliteReadOnlyPolicy', () {
    test(
      'accepts a non-empty path and always disables write/create features',
      () {
        final policy = SqliteReadOnlyPolicy.validate('/fixtures/sample.db');

        expect(policy.databasePath, '/fixtures/sample.db');
        expect(policy.readOnly, isTrue);
        expect(policy.createIfMissing, isFalse);
        expect(policy.loadExtensions, isFalse);
      },
    );

    test(
      'rejects empty and whitespace paths rather than implying a new DB',
      () {
        expect(
          () => SqliteReadOnlyPolicy.validate(''),
          throwsA(isA<InvalidSqlitePath>()),
        );
        expect(
          () => SqliteReadOnlyPolicy.validate('  '),
          throwsA(isA<InvalidSqlitePath>()),
        );
      },
    );

    test('rejects URI and caller-controlled open options', () {
      for (final path in <String>[
        'file:/tmp/data.db',
        'FILE:C:/data.db',
        '/tmp/data.db?mode=ro',
        '/tmp/data.db?mode=rwc',
        '/tmp/data.db?create=true',
        '/tmp/data.db?loadExtensions=true',
        '/tmp/data.db#fragment',
        '/tmp/data\u0000.db',
      ]) {
        expect(
          () => SqliteReadOnlyPolicy.validate(path),
          throwsA(isA<InvalidSqlitePath>()),
          reason: 'must reject $path',
        );
      }
    });
  });
}
