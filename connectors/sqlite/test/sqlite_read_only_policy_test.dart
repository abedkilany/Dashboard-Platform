import 'package:flutter_test/flutter_test.dart';

import '../lib/src/sqlite_read_only_policy.dart';

void main() {
  group('SqliteReadOnlyPolicy', () {
    test('accepts a non-empty path and always disables write/create features', () {
      final policy = SqliteReadOnlyPolicy.validate('/fixtures/sample.db');

      expect(policy.databasePath, '/fixtures/sample.db');
      expect(policy.readOnly, isTrue);
      expect(policy.createIfMissing, isFalse);
      expect(policy.loadExtensions, isFalse);
    });

    test('rejects empty and whitespace paths rather than implying a new DB', () {
      expect(() => SqliteReadOnlyPolicy.validate(''), throwsA(isA<InvalidSqlitePath>()));
      expect(() => SqliteReadOnlyPolicy.validate('  '), throwsA(isA<InvalidSqlitePath>()));
    });
  });
}
