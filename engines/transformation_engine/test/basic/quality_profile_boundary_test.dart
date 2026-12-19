import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_distinct_quality.dart';
import '../../lib/src/basic/basic_types.dart';
import 'support.dart';

void main() {
  test('F033 marks complete input full and profiles an empty input', () {
    final complete = BasicDistinctQuality.analyzeQuality(
      input: batch(columns: integerColumn, rows: integerRows),
      columnIds: const <String>['n'],
      context: context(),
    );
    expect(complete.sampled, isFalse);
    expect(complete.rowCount, 1);
    expect(complete.columns.single.distinctCount, 1);

    final empty = BasicDistinctQuality.analyzeQuality(
      input: batch(columns: integerColumn, rows: const <List<TypedValue>>[]),
      columnIds: const <String>['n'],
      context: context(),
    );
    expect(empty.sampled, isFalse);
    expect(empty.rowCount, 0);
    expect(empty.columns.single.rowCount, 0);
    expect(empty.columns.single.nullCount, 0);
    expect(empty.columns.single.distinctCount, 0);
    expect(empty.columns.single.errorCount, 0);
    expect(empty.issues, isEmpty);
  });

  test('F033 rejects empty, missing, duplicate, and invalid caps', () {
    final input = batch(columns: integerColumn, rows: integerRows);
    for (final ids in <List<String>>[
      const <String>[],
      const <String>['missing'],
      const <String>['n', 'n'],
    ]) {
      expect(
        () => BasicDistinctQuality.analyzeQuality(
          input: input,
          columnIds: ids,
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    }
    for (final cap in <int>[0, 101]) {
      expect(
        () => BasicDistinctQuality.analyzeQuality(
          input: input,
          columnIds: const <String>['n'],
          context: context(),
          maxDistinctValues: cap,
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    }
    expect(
      () => BasicDistinctQuality.analyzeQuality(
        input: input,
        columnIds: const <String>['n'],
        context: context(),
        maxIssueRecords: 513,
      ),
      throwsA(isA<BasicOperatorFailure>()),
    );
  });

  test('F033 distinguishes nullable nulls from required-column violations', () {
    final input = batch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'optional', name: 'Optional', logicalType: 'text'),
        QueryColumn(
          id: 'required',
          name: 'Required',
          logicalType: 'integer',
          nullable: false,
        ),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[NullValue(), NullValue()],
      ],
    );
    final report = BasicDistinctQuality.analyzeQuality(
      input: input,
      columnIds: const <String>['optional', 'required'],
      context: context(),
    );

    expect(report.columns[0].nullCount, 1);
    expect(report.columns[0].errorCount, 0);
    expect(report.columns[1].nullCount, 1);
    expect(report.columns[1].errorCount, 1);
    expect(report.columns[1].errorReasons, const <String, int>{
      'non_nullable_null': 1,
    });
    expect(report.issues.single.code, 'non_nullable_null');
  });

  test('F033 zero issue allowance preserves counts and marks truncation', () {
    final input = batch(
      columns: integerColumn,
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('bad-1')],
        <TypedValue>[TextValue('bad-2')],
      ],
    );
    final report = BasicDistinctQuality.analyzeQuality(
      input: input,
      columnIds: const <String>['n'],
      context: context(),
      maxIssueRecords: 0,
    );
    expect(report.columns.single.errorCount, 2);
    expect(report.columns.single.errorReasons, const <String, int>{
      'type_mismatch': 2,
    });
    expect(report.issues, isEmpty);
    expect(report.issuesTruncated, isTrue);
  });

  test('F025 accepts error discovery exactly at row and issue caps', () {
    final input = batch(
      columns: integerColumn,
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('invalid-1')],
        <TypedValue>[TextValue('invalid-2')],
      ],
    );
    final report = BasicDistinctQuality.discoverRowsWithErrors(
      input: input,
      maxErrorRows: 2,
      maxIssueRecords: 2,
      context: context(),
    );

    expect(report.errorRowCount, 2);
    expect(report.errorRows.map((row) => row.rowIndex).toList(), <int>[0, 1]);
    expect(report.issues, hasLength(2));
    expect(report.errorReasons, const <String, int>{'type_mismatch': 2});
  });
}
