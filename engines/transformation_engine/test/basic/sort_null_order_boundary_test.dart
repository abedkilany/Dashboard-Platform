import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_filter_sort.dart';
import '../../lib/src/basic/basic_types.dart';
import 'support.dart';

void main() {
  test('F021 keeps null placement explicit regardless of sort direction', () {
    final input = batch(
      columns: integerColumn,
      rows: const <List<TypedValue>>[
        <TypedValue>[IntegerValue(1)],
        <TypedValue>[NullValue()],
        <TypedValue>[IntegerValue(3)],
      ],
    );
    final descending = BasicFilterSort.sortRows(
      input: input,
      keys: const <BasicSortKey>[
        BasicSortKey(columnId: 'n', ascending: false, nullsFirst: true),
      ],
      context: context(),
    );
    expect(descending.rows, const <List<TypedValue>>[
      <TypedValue>[NullValue()],
      <TypedValue>[IntegerValue(3)],
      <TypedValue>[IntegerValue(1)],
    ]);

    final ascending = BasicFilterSort.sortRows(
      input: input,
      keys: const <BasicSortKey>[
        BasicSortKey(columnId: 'n', ascending: true, nullsFirst: true),
      ],
      context: context(),
    );
    expect(ascending.rows.first.single, const NullValue());
    expect(
      ascending.rows.skip(1).map((row) => row.single).toList(),
      const <TypedValue>[IntegerValue(1), IntegerValue(3)],
    );
  });
}
