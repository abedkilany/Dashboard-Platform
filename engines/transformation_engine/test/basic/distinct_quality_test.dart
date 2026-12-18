import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_distinct_quality.dart';
import '../../lib/src/basic/basic_filter_sort.dart';
import '../../lib/src/basic/basic_operator_descriptor.dart';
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

    test('discovers typed error rows without dropping or mutating them', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(1), TextValue('valid')],
          <TypedValue>[TextValue('bad'), TextValue('invalid')],
          <TypedValue>[NullValue(), TextValue('null-but-allowed')],
        ],
        partial: true,
      );
      final report = BasicDistinctQuality.discoverRowsWithErrors(
        input: input,
        columnIds: const <String>['n'],
        context: context(),
      );
      expect(report.sampled, isTrue);
      expect(report.sampleRowCount, 3);
      expect(report.errorRowCount, 1);
      expect(report.errorRows.single.rowIndex, 1);
      expect(report.errorRows.single.values, input.rows[1]);
      expect(report.issues.single.code, 'type_mismatch');
      expect(report.errorReasons, const <String, int>{'type_mismatch': 1});
      expect(input.rows, hasLength(3));
    });

    test('uses conversion errors as an in-memory side channel', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(1)],
          <TypedValue>[NullValue()],
        ],
      );
      final report = BasicDistinctQuality.discoverRowsWithErrors(
        input: input,
        inputErrorIssues: const <BasicRowIssue>[
          BasicRowIssue(rowIndex: 1, columnId: 'n', code: 'conversion_failed'),
        ],
        context: context(),
      );
      expect(report.errorRowCount, 1);
      expect(report.errorRows.single.rowIndex, 1);
      expect(report.errorReasons, const <String, int>{'conversion_failed': 1});
      expect(report.issues.single.code, 'conversion_failed');
    });

    test('marks a continuation cursor as an incomplete profile sample', () {
      final input = QueryBatch(
        columns: integerColumn,
        rows: integerRows,
        partial: false,
        continuation: 'next-page',
      );
      final report = BasicDistinctQuality.analyzeQuality(
        input: input,
        columnIds: const <String>['n'],
        context: context(),
      );
      expect(report.sampled, isTrue);
      expect(report.columns.single.nullCount, 0);
      expect(report.errorReasons, isEmpty);
    });

    test('rejects unsafe side-channel markers and bounds discovered rows', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('bad')],
          <TypedValue>[TextValue('also bad')],
        ],
      );
      expect(
        () => BasicDistinctQuality.discoverRowsWithErrors(
          input: input,
          inputErrorIssues: const <BasicRowIssue>[
            BasicRowIssue(
              rowIndex: 99,
              columnId: 'n',
              code: 'conversion_failed',
            ),
          ],
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
      final bounded = BasicDistinctQuality.discoverRowsWithErrors(
        input: input,
        maxErrorRows: 1,
        maxIssueRecords: 1,
        context: context(),
      );
      expect(bounded.errorRowCount, 2);
      expect(bounded.errorRows, hasLength(1));
      expect(bounded.errorRowsTruncated, isTrue);
      expect(bounded.issuesTruncated, isTrue);
    });
  });

  group('W02-C0.3.0 basic operator descriptors', () {
    test('describes typed operator fields and rejects unknown arguments', () {
      final select = BasicOperatorDescriptor.forId('selectColumns')!;
      select.validateArguments(<String, TransformArgument>{
        'columnIds': ListTransformArgument(<TransformArgument>[
          ScalarTransformArgument(TextValue('n')),
        ]),
      });
      expect(
        () => select.validateArguments(<String, TransformArgument>{
          'columnIds': ListTransformArgument(<TransformArgument>[
            ScalarTransformArgument(TextValue('n')),
          ]),
          'extra': ScalarTransformArgument(TextValue('ignored')),
        }),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });

    test('parses bounded compound and explicit null predicates', () {
      final predicate = BasicStructuredPredicate.parse(
        RecordTransformArgument(<String, TransformArgument>{
          'op': const ScalarTransformArgument(TextValue('and')),
          'args': ListTransformArgument(<TransformArgument>[
            RecordTransformArgument(<String, TransformArgument>{
              'op': const ScalarTransformArgument(TextValue('gte')),
              'columnId': const ScalarTransformArgument(TextValue('n')),
              'value': const ScalarTransformArgument(IntegerValue(2)),
            }),
            RecordTransformArgument(<String, TransformArgument>{
              'op': const ScalarTransformArgument(TextValue('not')),
              'arg': RecordTransformArgument(<String, TransformArgument>{
                'op': const ScalarTransformArgument(TextValue('isNull')),
                'columnId': const ScalarTransformArgument(TextValue('n')),
              }),
            }),
          ]),
        }),
      );
      expect(predicate, isA<BasicPredicateAnd>());
      final filtered = BasicFilterSort.filterRowsByPredicate(
        input: batch(
          columns: integerColumn,
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(2)],
            <TypedValue>[NullValue()],
            <TypedValue>[IntegerValue(1)],
          ],
        ),
        predicate: predicate,
        context: context(),
      );
      expect(filtered.rows, const <List<TypedValue>>[
        <TypedValue>[IntegerValue(2)],
      ]);
      expect(
        () => BasicStructuredPredicate.parse(
          RecordTransformArgument(<String, TransformArgument>{
            'op': const ScalarTransformArgument(TextValue('eq')),
            'columnId': const ScalarTransformArgument(TextValue('n')),
            'value': const ScalarTransformArgument(NullValue()),
          }),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });
  });
}
