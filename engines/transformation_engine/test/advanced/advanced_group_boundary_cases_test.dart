import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_transformations.dart';
import 'package:test/test.dart';

QueryColumn _column(
  String id,
  String name,
  String type, {
  bool nullable = false,
}) => QueryColumn(id: id, name: name, logicalType: type, nullable: nullable);

QueryBatch _batch(List<QueryColumn> columns, List<List<TypedValue>> rows) =>
    QueryBatch(columns: columns, rows: rows, partial: false);

OperationContext _context() => OperationContext(
  correlationId: 'advanced-group-boundary-fixture',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  budget: ExecutionBudget(
    maxRows: 100,
    maxBytes: 100000,
    timeout: const Duration(seconds: 5),
    maxConcurrency: 1,
  ),
);

QueryBatch _value(EngineResult<QueryBatch> result) {
  expect(result, isA<EngineSuccess<QueryBatch>>());
  return (result as EngineSuccess<QueryBatch>).value;
}

String _failureCode(EngineResult<QueryBatch> result) {
  expect(result, isA<EngineFailed<QueryBatch>>());
  return (result as EngineFailed<QueryBatch>).failure.code;
}

void main() {
  test('group enforces its configured group count bound', () {
    final input = _batch(
      <QueryColumn>[
        _column('key', 'Key', 'text'),
        _column('value', 'Value', 'integer'),
      ],
      <List<TypedValue>>[
        <TypedValue>[const TextValue('A'), const IntegerValue(1)],
        <TypedValue>[const TextValue('B'), const IntegerValue(2)],
      ],
    );
    expect(
      _failureCode(
        GroupJoinAdvancedOperators.group(
          input,
          const GroupSpec(
            keyColumnIds: <String>['key'],
            aggregates: <GroupAggregateSpec>[
              GroupAggregateSpec(
                output: OutputColumnSpec(
                  id: 'count',
                  name: 'Count',
                  logicalType: 'integer',
                ),
                operation: 'countRows',
              ),
            ],
            maxGroups: 1,
          ),
          _context(),
        ),
      ),
      'D04_BUDGET_EXCEEDED',
    );
  });

  test(
    'countListItems includes null entries and distinguishes countValues',
    () {
      final input = _batch(
        <QueryColumn>[
          _column('group', 'Group', 'text'),
          _column('items', 'Items', 'integer', nullable: true),
        ],
        <List<TypedValue>>[
          <TypedValue>[const TextValue('A'), const IntegerValue(1)],
          <TypedValue>[const TextValue('A'), const NullValue()],
          <TypedValue>[const TextValue('B'), const NullValue()],
        ],
      );
      final grouped = _value(
        GroupJoinAdvancedOperators.group(
          input,
          const GroupSpec(
            keyColumnIds: <String>['group'],
            aggregates: <GroupAggregateSpec>[
              GroupAggregateSpec(
                output: OutputColumnSpec(
                  id: 'items-count',
                  name: 'Items count',
                  logicalType: 'integer',
                ),
                operation: 'countListItems',
                sourceColumnId: 'items',
              ),
              GroupAggregateSpec(
                output: OutputColumnSpec(
                  id: 'values-count',
                  name: 'Values count',
                  logicalType: 'integer',
                ),
                operation: 'countValues',
                sourceColumnId: 'items',
              ),
            ],
          ),
          _context(),
        ),
      );
      expect(grouped.rows, <List<TypedValue>>[
        <TypedValue>[
          const TextValue('A'),
          const IntegerValue(2),
          const IntegerValue(1),
        ],
        <TypedValue>[
          const TextValue('B'),
          const IntegerValue(1),
          const IntegerValue(0),
        ],
      ]);
    },
  );

  test('countListItems returns zero for an empty global group', () {
    final input = _batch(<QueryColumn>[
      _column('group', 'Group', 'text'),
      _column('items', 'Items', 'integer', nullable: true),
    ], <List<TypedValue>>[]);
    final output = _value(
      GroupJoinAdvancedOperators.group(
        input,
        const GroupSpec(
          keyColumnIds: <String>[],
          aggregates: <GroupAggregateSpec>[
            GroupAggregateSpec(
              output: OutputColumnSpec(
                id: 'items-count',
                name: 'Items count',
                logicalType: 'integer',
              ),
              operation: 'countListItems',
              sourceColumnId: 'items',
            ),
          ],
        ),
        _context(),
      ),
    );
    expect(output.rows, <List<TypedValue>>[
      <TypedValue>[const IntegerValue(0)],
    ]);
  });
}
