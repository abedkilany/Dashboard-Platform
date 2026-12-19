import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_filter_sort.dart';
import '../../lib/src/basic/basic_types.dart';
import 'support.dart';

void main() {
  test('F020 evaluates nested predicates and ordinal text operators', () {
    final rows = batch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'name', name: 'Name', logicalType: 'text'),
        QueryColumn(id: 'rank', name: 'Rank', logicalType: 'integer'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('alpha'), IntegerValue(1)],
        <TypedValue>[TextValue('Alpha'), IntegerValue(2)],
        <TypedValue>[TextValue('beta'), IntegerValue(3)],
        <TypedValue>[NullValue(), NullValue()],
      ],
    );
    final nested = BasicFilterSort.filterRowsByPredicate(
      input: rows,
      predicate: BasicPredicateAnd(<BasicPredicate>[
        const BasicPredicateLeaf(
          columnId: 'name',
          operatorId: 'startsWith',
          value: TextValue('a'),
        ),
        BasicPredicateNot(
          const BasicPredicateLeaf(
            columnId: 'name',
            operatorId: 'endsWith',
            value: TextValue('z'),
          ),
        ),
        BasicPredicateOr(<BasicPredicate>[
          const BasicPredicateLeaf(
            columnId: 'rank',
            operatorId: 'gte',
            value: IntegerValue(2),
          ),
          const BasicPredicateLeaf(
            columnId: 'name',
            operatorId: 'contains',
            value: TextValue('ph'),
          ),
        ]),
      ]),
      context: context(),
    );

    expect(nested.rows, const <List<TypedValue>>[
      <TypedValue>[TextValue('alpha'), IntegerValue(1)],
    ]);
  });

  test('F020 rejects empty groups and null comparison literals', () {
    final rows = batch(columns: integerColumn, rows: integerRows);
    for (final predicate in <BasicPredicate>[
      BasicPredicateAnd(const <BasicPredicate>[]),
      const BasicPredicateLeaf(
        columnId: 'n',
        operatorId: 'eq',
        value: NullValue(),
      ),
    ]) {
      expect(
        () => BasicFilterSort.filterRowsByPredicate(
          input: rows,
          predicate: predicate,
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    }
  });
}
