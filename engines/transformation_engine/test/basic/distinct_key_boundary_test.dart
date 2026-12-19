import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_distinct_quality.dart';
import '../../lib/src/basic/basic_error_aware_operators.dart';
import '../../lib/src/basic/basic_error_side_channel.dart';
import '../../lib/src/basic/basic_types.dart';
import 'support.dart';

void main() {
  test('F024 deduplicates null keys without merging zero or empty text', () {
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

  test('F024 fails closed on error markers in keys and non-key cells', () {
    final input = batch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'key', name: 'Key', logicalType: 'integer'),
        QueryColumn(id: 'value', name: 'Value', logicalType: 'text'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[IntegerValue(1), NullValue()],
      ],
    );
    final nonKeyMarkedPage = BasicErrorSideChannel.fromBasicIssues(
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
        input: nonKeyMarkedPage,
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
}
