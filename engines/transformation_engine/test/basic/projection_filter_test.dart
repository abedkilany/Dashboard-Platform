import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_filter_sort.dart';
import '../../lib/src/basic/basic_projection.dart';
import '../../lib/src/basic/basic_types.dart';
import 'support.dart';

void main() {
  group('AC-F018 projection', () {
    test('selects stable IDs and leaves the input unchanged', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'a', name: 'A', logicalType: 'integer'),
          QueryColumn(id: 'b', name: 'B', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(2), TextValue('two')],
        ],
      );
      final output = BasicProjection.selectColumns(
        input: input,
        columnIds: const <String>['b'],
        context: context(),
      );
      expect(output.columns.map((column) => column.id), <String>['b']);
      expect(output.rows.single, const <TypedValue>[TextValue('two')]);
      expect(input.columns, hasLength(2));
      expect(input.rows.single, hasLength(2));
    });

    test('rejects a missing column', () {
      expect(
        () => BasicProjection.selectColumns(
          input: batch(columns: integerColumn, rows: integerRows),
          columnIds: const <String>['missing'],
          context: context(),
        ),
        throwsA(
          isA<BasicOperatorFailure>().having(
            (failure) => failure.code,
            'code',
            'unknown_column',
          ),
        ),
      );
    });
  });

  group('AC-F019 rename', () {
    test('keeps stable ID and rejects duplicate scoped aliases', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'left', name: 'Left', logicalType: 'text'),
          QueryColumn(id: 'right', name: 'Right', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('a'), TextValue('b')],
        ],
      );
      final renamed = BasicProjection.renameColumns(
        input: input,
        newNames: const <String, String>{'left': 'Renamed'},
        context: context(),
      );
      expect(renamed.columns.first.id, 'left');
      expect(renamed.columns.first.name, 'Renamed');
      expect(input.columns.first.name, 'Left');
      expect(
        () => BasicProjection.renameColumns(
          input: input,
          newNames: const <String, String>{'left': 'Same', 'right': 'Same'},
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });
  });

  group('AC-F020 typed filtering', () {
    final input = batch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[IntegerValue(1)],
        <TypedValue>[NullValue()],
        <TypedValue>[IntegerValue(0)],
      ],
    );

    test('keeps zero distinct and does not match null for equality', () {
      final output = BasicFilterSort.filterRows(
        input: input,
        filter: const BasicFilter(
          columnId: 'n',
          operatorId: 'eq',
          value: IntegerValue(0),
        ),
        context: context(),
      );
      expect(output.rows, const <List<TypedValue>>[
        <TypedValue>[IntegerValue(0)],
      ]);
    });

    test('supports explicit null tests and rejects unknown operators', () {
      final nulls = BasicFilterSort.filterRows(
        input: input,
        filter: const BasicFilter(columnId: 'n', operatorId: 'is_null'),
        context: context(),
      );
      expect(nulls.rows, const <List<TypedValue>>[
        <TypedValue>[NullValue()],
      ]);
      expect(
        () => BasicFilterSort.filterRows(
          input: input,
          filter: const BasicFilter(
            columnId: 'n',
            operatorId: 'approximately',
            value: IntegerValue(1),
          ),
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });
  });

  test('honors cancellation before starting an operator', () {
    final cancelled = CancellationToken()..cancel();
    expect(
      () => BasicProjection.selectColumns(
        input: batch(columns: integerColumn, rows: integerRows),
        columnIds: const <String>['n'],
        context: context(cancellation: cancelled),
      ),
      throwsA(
        isA<BasicOperatorFailure>().having(
          (failure) => failure.code,
          'code',
          'cancelled',
        ),
      ),
    );
  });
}
