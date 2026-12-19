import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_distinct_quality.dart';
import '../../lib/src/basic/basic_error_aware_operators.dart';
import '../../lib/src/basic/basic_error_side_channel.dart';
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

    test('deduplicates null keys without merging zero or empty text', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[NullValue(), TextValue('')],
          <TypedValue>[NullValue(), TextValue('')],
          <TypedValue>[IntegerValue(0), TextValue('zero')],
          <TypedValue>[IntegerValue(0), NullValue()],
        ],
      );

      final byNumber = BasicDistinctQuality.distinctRows(
        input: input,
        keyColumnIds: const <String>['n'],
        context: context(),
      );
      expect(byNumber.rows, const <List<TypedValue>>[
        <TypedValue>[NullValue(), TextValue('')],
        <TypedValue>[IntegerValue(0), TextValue('zero')],
      ]);

      final byLabel = BasicDistinctQuality.distinctRows(
        input: input,
        keyColumnIds: const <String>['label'],
        context: context(),
      );
      expect(byLabel.rows, const <List<TypedValue>>[
        <TypedValue>[NullValue(), TextValue('')],
        <TypedValue>[IntegerValue(0), TextValue('zero')],
        <TypedValue>[IntegerValue(0), NullValue()],
      ]);

      final exactDistinctCap = BasicDistinctQuality.analyzeQuality(
        input: input,
        columnIds: const <String>['n'],
        context: context(),
        maxDistinctValues: 2,
      );
      expect(exactDistinctCap.columns.single.distinctCount, 2);
    });

    test('fails closed when any distinct input cell has an error marker', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'key', name: 'Key', logicalType: 'integer'),
          QueryColumn(id: 'value', name: 'Value', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(1), NullValue()],
        ],
      );
      final page = BasicErrorSideChannel.fromBasicIssues(
        input,
        const <BasicRowIssue>[
          BasicRowIssue(
            rowIndex: 0,
            columnId: 'value',
            code: 'conversion_invalid_value',
          ),
        ],
        context: context(),
      );

      expect(
        () => BasicErrorAwareOperators.distinctRows(
          input: page,
          keyColumnIds: const <String>['key'],
          context: context(),
        ),
        throwsA(
          isA<BasicOperatorFailure>().having(
            (failure) => failure.code,
            'code',
            'error_cell_distinct_unsupported',
          ),
        ),
      );

      final keyMarkedPage = BasicErrorSideChannel.fromBasicIssues(
        input,
        const <BasicRowIssue>[
          BasicRowIssue(
            rowIndex: 0,
            columnId: 'key',
            code: 'conversion_invalid_value',
          ),
        ],
        context: context(),
      );
      expect(
        () => BasicErrorAwareOperators.distinctRows(
          input: keyMarkedPage,
          keyColumnIds: const <String>['key'],
          context: context(),
        ),
        throwsA(
          isA<BasicOperatorFailure>().having(
            (failure) => failure.code,
            'code',
            'error_cell_distinct_key_unsupported',
          ),
        ),
      );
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
      expect(report.errorRows.single.values, const <TypedValue>[
        NullValue(),
        TextValue('invalid'),
      ]);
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
      expect(report.errorRows.single.values, const <TypedValue>[NullValue()]);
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

    test('marks a complete input as full and profiles an empty input', () {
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

    test('rejects empty, missing, duplicate, and out-of-budget selections', () {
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

    test('distinguishes nullable nulls from non-nullable violations', () {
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

    test(
      'zero issue allowance preserves error counts when examples are disabled',
      () {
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
      },
    );

    test('rejects invalid side-channel markers and fails on overflow', () {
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
      expect(
        () => BasicDistinctQuality.discoverRowsWithErrors(
          input: input,
          maxErrorRows: 1,
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
      expect(
        () => BasicDistinctQuality.discoverRowsWithErrors(
          input: input,
          maxIssueRecords: 1,
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });

    test('accepts error discovery exactly at row and issue limits', () {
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

    test(
      'restricts error selection and separates profile errors from nulls',
      () {
        final input = batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
            QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[NullValue(), TextValue('valid')],
          ],
        );
        const error = BasicRowIssue(
          rowIndex: 0,
          columnId: 'n',
          code: 'conversion_invalid_value',
        );
        final restricted = BasicDistinctQuality.discoverRowsWithErrors(
          input: input,
          columnIds: const <String>['label'],
          inputErrorIssues: const <BasicRowIssue>[error],
          context: context(),
        );
        expect(restricted.errorRowCount, 0);
        final profile = BasicDistinctQuality.analyzeQuality(
          input: input,
          columnIds: const <String>['n'],
          inputErrorIssues: const <BasicRowIssue>[error],
          context: context(),
        );
        expect(profile.columns.single.nullCount, 0);
        expect(profile.columns.single.errorCount, 1);
        expect(profile.columns.single.errorReasons, const <String, int>{
          'conversion_invalid_value': 1,
        });
      },
    );

    test('masks converted issue cells and maps only safe B05 codes', () {
      final raw = batch(
        columns: integerColumn,
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('private-invalid-value')],
        ],
      );
      final page = BasicErrorSideChannel.fromBasicIssues(
        raw,
        const <BasicRowIssue>[
          BasicRowIssue(
            rowIndex: 0,
            columnId: 'n',
            code: 'conversion_invalid_value',
          ),
        ],
        context: context(),
      );
      expect(page.batch.rows.single, const <TypedValue>[NullValue()]);
      expect(page.issues.single.code, 'conversion.invalid');
      expect(page.issues.single.rowIndex, 0);
      expect(page.issues.single.columnId, 'n');
      expect(
        BasicErrorSideChannel.toBasicIssues(page).single.code,
        'conversion_invalid_value',
      );
      expect(
        const BasicRowIssue(
          rowIndex: 0,
          columnId: 'n',
          code: 'raw exception',
        ).toTransformErrorCode(),
        'operator.error',
      );
      expect(
        () => BasicErrorSideChannel.fromBasicIssues(raw, const <BasicRowIssue>[
          BasicRowIssue(rowIndex: 0, columnId: 'n', code: 'type_mismatch'),
          BasicRowIssue(
            rowIndex: 0,
            columnId: 'n',
            code: 'conversion_invalid_value',
          ),
        ], context: context()),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });

    test('restricted error selection preserves all row issues in B05 form', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('bad-number'), IntegerValue(7)],
          <TypedValue>[IntegerValue(1), TextValue('clean')],
        ],
      );
      final inputPage = BasicErrorSideChannel.fromBasicIssues(
        input,
        const <BasicRowIssue>[
          BasicRowIssue(rowIndex: 0, columnId: 'label', code: 'type_mismatch'),
        ],
        context: context(),
      );
      final selected = BasicErrorAwareOperators.selectRowsWithErrors(
        input: inputPage,
        columnIds: const <String>['n'],
        context: context(),
      );
      expect(selected.batch.rows, const <List<TypedValue>>[
        <TypedValue>[NullValue(), NullValue()],
      ]);
      expect(selected.issues, hasLength(2));
      expect(selected.issues.map((issue) => issue.columnId), <String>[
        'n',
        'label',
      ]);
      expect(selected.issues.map((issue) => issue.rowIndex), <int>[0, 0]);
      expect(selected.issues.map((issue) => issue.code), <String>[
        'conversion.invalid',
        'conversion.invalid',
      ]);
    });

    test('error-aware projection and filter remap retained issues', () {
      final raw = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(1), TextValue('bad')],
          <TypedValue>[IntegerValue(2), TextValue('keep')],
        ],
      );
      final page = BasicErrorSideChannel.fromBasicIssues(
        raw,
        const <BasicRowIssue>[
          BasicRowIssue(rowIndex: 0, columnId: 'label', code: 'operator_error'),
        ],
        context: context(),
      );
      final projected = BasicErrorAwareOperators.selectColumns(
        input: page,
        columnIds: const <String>['label'],
        context: context(),
      );
      expect(projected.issues, hasLength(1));
      expect(projected.batch.rows.first.single, isA<NullValue>());

      final filtered = BasicErrorAwareOperators.filterRows(
        input: page,
        predicate: const BasicPredicateLeaf(
          columnId: 'n',
          operatorId: 'eq',
          value: IntegerValue(2),
        ),
        context: context(),
      );
      expect(filtered.batch.rows, const <List<TypedValue>>[
        <TypedValue>[IntegerValue(2), TextValue('keep')],
      ]);
      expect(filtered.issues, isEmpty);

      final laterIssue = BasicErrorSideChannel.fromBasicIssues(
        batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
            QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(1), TextValue('clean')],
            <TypedValue>[IntegerValue(2), TextValue('bad')],
          ],
        ),
        const <BasicRowIssue>[
          BasicRowIssue(rowIndex: 1, columnId: 'label', code: 'operator_error'),
        ],
        context: context(),
      );
      final reindexed = BasicErrorAwareOperators.filterRows(
        input: laterIssue,
        predicate: const BasicPredicateLeaf(
          columnId: 'n',
          operatorId: 'eq',
          value: IntegerValue(2),
        ),
        context: context(),
      );
      expect(reindexed.issues.single.rowIndex, 0);
      expect(reindexed.issues.single.columnId, 'label');
      expect(reindexed.batch.rows.single.last, isA<NullValue>());
    });

    test('fails closed when a predicate reads an error cell', () {
      final raw = batch(
        columns: integerColumn,
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('not-an-integer')],
        ],
      );
      final page = BasicErrorSideChannel.fromBasicIssues(
        raw,
        const <BasicRowIssue>[
          BasicRowIssue(rowIndex: 0, columnId: 'n', code: 'type_mismatch'),
        ],
        context: context(),
      );
      expect(
        () => BasicErrorAwareOperators.filterRows(
          input: page,
          predicate: const BasicPredicateLeaf(
            columnId: 'n',
            operatorId: 'eq',
            value: IntegerValue(1),
          ),
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });

    test(
      'error-aware conversion masks invalid cells and preserves clean cells',
      () {
        final input = BasicErrorSideChannel.fromBasicIssues(
          batch(
            columns: const <QueryColumn>[
              QueryColumn(id: 'n', name: 'N', logicalType: 'text'),
            ],
            rows: const <List<TypedValue>>[
              <TypedValue>[TextValue('12')],
              <TypedValue>[TextValue('private-invalid')],
            ],
          ),
          const <BasicRowIssue>[],
          context: context(),
        );
        final converted = BasicErrorAwareOperators.convertTypes(
          input: input,
          conversions: const <BasicColumnConversion>[
            BasicColumnConversion(columnId: 'n', targetType: 'integer'),
          ],
          context: context(),
        );
        expect(converted.batch.rows, const <List<TypedValue>>[
          <TypedValue>[IntegerValue(12)],
          <TypedValue>[NullValue()],
        ]);
        expect(converted.issues, hasLength(1));
        expect(converted.issues.single.code, 'conversion.invalid');
        expect(converted.issues.single.rowIndex, 1);
        expect(converted.issues.single.columnId, 'n');
      },
    );

    test(
      'normalizes schema-invalid cells before projection can publish them',
      () {
        final input = batch(
          columns: integerColumn,
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('raw-invalid')],
          ],
        );
        final projected = BasicErrorAwareOperators.selectColumns(
          input: (batch: input, issues: const <BasicErrorIssue>[]),
          columnIds: const <String>['n'],
          context: context(),
        );
        expect(projected.batch.rows.single, const <TypedValue>[NullValue()]);
        expect(projected.issues, hasLength(1));
        expect(projected.issues.single.code, 'conversion.invalid');
      },
    );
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
