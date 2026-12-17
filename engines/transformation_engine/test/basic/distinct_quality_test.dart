import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_distinct_quality.dart';
import '../../lib/src/basic/basic_types.dart';
import 'support.dart';

void main() {
  group('AC-F024 distinct keys', () {
    test('keeps the first full row for selected keys only', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'key', name: 'Key', logicalType: 'integer'),
          QueryColumn(id: 'value', name: 'Value', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(1), TextValue('first')],
          <TypedValue>[IntegerValue(1), TextValue('second')],
          <TypedValue>[IntegerValue(2), TextValue('third')],
        ],
      );
      final output = BasicDistinctQuality.distinctRows(
        input: input,
        keyColumnIds: const <String>['key'],
        context: context(),
      );
      expect(output.rows, const <List<TypedValue>>[
        <TypedValue>[IntegerValue(1), TextValue('first')],
        <TypedValue>[IntegerValue(2), TextValue('third')],
      ]);
      expect(input.rows, hasLength(3));
    });
  });

  group('AC-F025/F033 quality', () {
    test('reports null, distinct, type errors and sampled scope', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(
            id: 'n',
            name: 'N',
            logicalType: 'integer',
            nullable: true,
          ),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(1)],
          <TypedValue>[IntegerValue(1)],
          <TypedValue>[NullValue()],
          <TypedValue>[TextValue('invalid')],
        ],
        partial: true,
      );
      final report = BasicDistinctQuality.analyzeQuality(
        input: input,
        columnIds: const <String>['n'],
        context: context(),
      );
      expect(report.sampled, isTrue);
      expect(report.rowCount, 4);
      expect(report.columns.single.nullCount, 1);
      expect(report.columns.single.distinctCount, 1);
      expect(report.columns.single.errorCount, 1);
      expect(report.issues.single.code, 'type_mismatch');
      expect(report.issues.single.rowIndex, 3);
    });

    test('bounds issue examples and rejects an exceeded distinct cap', () {
      final invalid = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('bad')],
          <TypedValue>[TextValue('also bad')],
        ],
      );
      final report = BasicDistinctQuality.analyzeQuality(
        input: invalid,
        columnIds: const <String>['n'],
        context: context(),
        maxDistinctValues: 1,
        maxIssueRecords: 1,
      );
      expect(report.columns.single.errorCount, 2);
      expect(report.issues, hasLength(1));
      expect(report.issuesTruncated, isTrue);
      expect(
        () => BasicDistinctQuality.analyzeQuality(
          input: batch(
            columns: integerColumn,
            rows: const <List<TypedValue>>[
              <TypedValue>[IntegerValue(1)],
              <TypedValue>[IntegerValue(2)],
            ],
          ),
          columnIds: const <String>['n'],
          context: context(),
          maxDistinctValues: 1,
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });
  });
}
