import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_transformations.dart';
import 'package:test/test.dart';

QueryColumn _column(String id, String name, String type) =>
    QueryColumn(id: id, name: name, logicalType: type);

QueryBatch _batch(List<QueryColumn> columns, List<List<TypedValue>> rows) =>
    QueryBatch(columns: columns, rows: rows, partial: false);

OperationContext _context({
  CancellationToken? cancellation,
  int maxRows = 100,
  int maxBytes = 100000,
}) => OperationContext(
  correlationId: 'fixture-request',
  cancellation: cancellation ?? CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  budget: ExecutionBudget(
    maxRows: maxRows,
    maxBytes: maxBytes,
    timeout: const Duration(seconds: 5),
    maxConcurrency: 1,
  ),
);

String _describe(TypedValue value) => switch (value) {
  NullValue() => 'null',
  BooleanValue(:final value) => 'bool:$value',
  IntegerValue(:final value) => 'int:$value',
  DecimalValue(:final value) => 'decimal:$value',
  TextValue(:final value) => 'text:$value',
  DateTimeValue(:final value) => 'date:${value.toUtc().toIso8601String()}',
  BinaryValue(:final value) => 'binary:${value.length}',
};

QueryBatch _value(EngineResult<QueryBatch> result) {
  expect(result, isA<EngineSuccess<QueryBatch>>());
  return (result as EngineSuccess<QueryBatch>).value;
}

String _failureCode(EngineResult<QueryBatch> result) {
  expect(result, isA<EngineFailed<QueryBatch>>());
  return (result as EngineFailed<QueryBatch>).failure.code;
}

void main() {
  group('join and append', () {
    test('full nested join disambiguates duplicate column names and keeps unmatched rows', () {
      final left = _batch(
        <QueryColumn>[
          _column('id', 'ID', 'integer'),
          _column('label', 'Label', 'text'),
        ],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1), const TextValue('L1')],
          <TypedValue>[const IntegerValue(2), const TextValue('L2')],
        ],
      );
      final right = _batch(
        <QueryColumn>[
          _column('id', 'ID', 'decimal'),
          _column('label', 'Label', 'text'),
        ],
        <List<TypedValue>>[
          <TypedValue>[const DecimalValue('1'), const TextValue('R1')],
          <TypedValue>[const DecimalValue('3'), const TextValue('R3')],
        ],
      );
      final output = _value(
        NestedJoinAdvancedOperator.nestedJoin(
          left,
          right,
          const NestedJoinSpec(
            leftKeyIds: <String>['id'],
            rightKeyIds: <String>['id'],
            kind: JoinKind.full,
            maxOutputRows: 10,
          ),
          _context(),
        ),
      );
      expect(output.columns.map((column) => column.name).toList(), <String>[
        'ID',
        'Label',
        'right.ID',
        'right.Label',
      ]);
      expect(output.rows.length, 3);
      expect(output.rows.first.map(_describe).toList(), <String>[
        'int:1',
        'text:L1',
        'decimal:1',
        'text:R1',
      ]);

      final duplicateRight = _batch(
        <QueryColumn>[_column('id', 'ID', 'integer')],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1)],
          <TypedValue>[const IntegerValue(1)],
        ],
      );
      expect(
        _failureCode(
          NestedJoinAdvancedOperator.nestedJoin(
            left,
            duplicateRight,
            const NestedJoinSpec(
              leftKeyIds: <String>['id'],
              rightKeyIds: <String>['id'],
              kind: JoinKind.inner,
              maxOutputRows: 10,
              maxFanoutPerLeftRow: 1,
            ),
            _context(),
          ),
        ),
        'D04_JOIN_FANOUT_LIMIT',
      );
    });

    test('append rejects schema drift', () {
      final left = _batch(
        <QueryColumn>[_column('id', 'ID', 'integer')],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1)],
        ],
      );
      final right = _batch(
        <QueryColumn>[_column('other-id', 'ID', 'integer')],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(2)],
        ],
      );
      expect(
        _failureCode(
          AppendAdvancedOperator.append(
            AppendSpec(inputs: <QueryBatch>[left, right]),
            _context(),
          ),
        ),
        'D04_SCHEMA_MISMATCH',
      );
    });

    test('append requires two ordered inputs', () {
      final input = _batch(
        <QueryColumn>[_column('id', 'ID', 'integer')],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1)],
        ],
      );
      expect(
        _failureCode(
          AppendAdvancedOperator.append(
            AppendSpec(inputs: <QueryBatch>[input]),
            _context(),
          ),
        ),
        'D04_ARGUMENT_INVALID',
      );
    });

    test('append checks cumulative bytes across individually valid inputs', () {
      QueryBatch input(String value) => _batch(
        <QueryColumn>[_column('text', 'Text', 'text')],
        <List<TypedValue>>[
          <TypedValue>[TextValue(List<String>.filled(30, value).join())],
        ],
      );
      expect(
        _failureCode(
          AppendAdvancedOperator.append(
            AppendSpec(inputs: <QueryBatch>[input('a'), input('b')]),
            _context(maxBytes: 300),
          ),
        ),
        'D04_BUDGET_EXCEEDED',
      );
    });

    test(
      'nested join checks cumulative output bytes before row allocation',
      () {
        final left = _batch(
          <QueryColumn>[_column('left', 'Left', 'text')],
          <List<TypedValue>>[
            <TypedValue>[TextValue(List<String>.filled(40, 'a').join())],
          ],
        );
        final right = _batch(
          <QueryColumn>[_column('right', 'Right', 'text')],
          <List<TypedValue>>[
            <TypedValue>[TextValue(List<String>.filled(40, 'b').join())],
          ],
        );

        expect(
          _failureCode(
            NestedJoinAdvancedOperator.nestedJoin(
              left,
              right,
              const NestedJoinSpec(
                leftKeyIds: <String>['left'],
                rightKeyIds: <String>['right'],
                kind: JoinKind.inner,
                maxOutputRows: 10,
              ),
              _context(maxBytes: 300),
            ),
          ),
          'D04_BUDGET_EXCEEDED',
        );
      },
    );

    test('nested join preserves partial input state', () {
      final left = QueryBatch(
        columns: <QueryColumn>[_column('id', 'ID', 'integer')],
        rows: <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1)],
        ],
        partial: true,
      );
      final right = _batch(
        <QueryColumn>[_column('right-id', 'Right ID', 'integer')],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1)],
        ],
      );
      final output = _value(
        NestedJoinAdvancedOperator.nestedJoin(
          left,
          right,
          const NestedJoinSpec(
            leftKeyIds: <String>['id'],
            rightKeyIds: <String>['right-id'],
            kind: JoinKind.inner,
            maxOutputRows: 10,
          ),
          _context(),
        ),
      );
      expect(output.partial, isTrue);
    });

    test('join uses canonical numeric keys and keeps null matching explicit', () {
      final left = _batch(
        <QueryColumn>[
          _column('key', 'Key', 'integer'),
          _column('left-value', 'Left value', 'text'),
        ],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1), const TextValue('one')],
          <TypedValue>[const IntegerValue(2), const TextValue('two')],
          <TypedValue>[const NullValue(), const TextValue('unknown')],
        ],
      );
      final right = _batch(
        <QueryColumn>[
          _column('right-key', 'Key', 'decimal'),
          _column('right-value', 'Value', 'text'),
        ],
        <List<TypedValue>>[
          <TypedValue>[const DecimalValue('1'), const TextValue('matched')],
          <TypedValue>[const NullValue(), const TextValue('null-key')],
        ],
      );

      final unmatchedNull = _value(
        NestedJoinAdvancedOperator.nestedJoin(
          left,
          right,
          const NestedJoinSpec(
            leftKeyIds: <String>['key'],
            rightKeyIds: <String>['right-key'],
            kind: JoinKind.left,
            maxOutputRows: 10,
          ),
          _context(),
        ),
      );
      expect(unmatchedNull.rows.length, 3);
      expect(unmatchedNull.rows[0].last, const TextValue('matched'));
      expect(unmatchedNull.rows[2].last, isA<NullValue>());
      expect(unmatchedNull.columns.last.nullable, isTrue);

      final matchedNull = _value(
        NestedJoinAdvancedOperator.nestedJoin(
          left,
          right,
          const NestedJoinSpec(
            leftKeyIds: <String>['key'],
            rightKeyIds: <String>['right-key'],
            kind: JoinKind.left,
            maxOutputRows: 10,
            nullsEqual: true,
          ),
          _context(),
        ),
      );
      expect(matchedNull.rows[2].last, const TextValue('null-key'));
    });

    test('join rejects incompatible key types and bounded output overflow', () {
      final integerKey = _batch(
        <QueryColumn>[_column('key', 'Key', 'integer')],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1)],
          <TypedValue>[const IntegerValue(2)],
        ],
      );
      final textKey = _batch(
        <QueryColumn>[_column('key', 'Key', 'text')],
        <List<TypedValue>>[
          <TypedValue>[const TextValue('1')],
        ],
      );
      const spec = NestedJoinSpec(
        leftKeyIds: <String>['key'],
        rightKeyIds: <String>['key'],
        kind: JoinKind.left,
        maxOutputRows: 10,
      );
      expect(
        _failureCode(
          NestedJoinAdvancedOperator.nestedJoin(
            integerKey,
            textKey,
            spec,
            _context(),
          ),
        ),
        'D04_TYPE_MISMATCH',
      );
      expect(
        _failureCode(
          NestedJoinAdvancedOperator.nestedJoin(
            integerKey,
            integerKey,
            const NestedJoinSpec(
              leftKeyIds: <String>['key'],
              rightKeyIds: <String>['key'],
              kind: JoinKind.full,
              maxOutputRows: 1,
            ),
            _context(),
          ),
        ),
        'D04_JOIN_ROW_LIMIT',
      );
    });

    test('group creates an empty global aggregate and rejects invalid sums', () {
      final empty = _batch(
        <QueryColumn>[_column('amount', 'Amount', 'integer')],
        <List<TypedValue>>[],
      );
      final global = _value(
        GroupJoinAdvancedOperators.group(
          empty,
          const GroupSpec(
            keyColumnIds: <String>[],
            aggregates: <GroupAggregateSpec>[
              GroupAggregateSpec(
                output: OutputColumnSpec(
                  id: 'rows',
                  name: 'Rows',
                  logicalType: 'integer',
                ),
                operation: 'countRows',
              ),
              GroupAggregateSpec(
                output: OutputColumnSpec(
                  id: 'total',
                  name: 'Total',
                  logicalType: 'integer',
                ),
                operation: 'sum',
                sourceColumnId: 'amount',
              ),
            ],
          ),
          _context(),
        ),
      );
      expect(global.rows, <List<TypedValue>>[
        <TypedValue>[const IntegerValue(0), const NullValue()],
      ]);

      final text = _batch(
        <QueryColumn>[_column('value', 'Value', 'text')],
        <List<TypedValue>>[
          <TypedValue>[const TextValue('not numeric')],
        ],
      );
      expect(
        _failureCode(
          GroupJoinAdvancedOperators.group(
            text,
            const GroupSpec(
              keyColumnIds: <String>[],
              aggregates: <GroupAggregateSpec>[
                GroupAggregateSpec(
                  output: OutputColumnSpec(
                    id: 'total',
                    name: 'Total',
                    logicalType: 'text',
                  ),
                  operation: 'sum',
                  sourceColumnId: 'value',
                ),
              ],
            ),
            _context(),
          ),
        ),
        'D04_TYPE_MISMATCH',
      );
    });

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

    test('group countListItems includes null entries and handles empty input', () {
      final input = QueryBatch(
        columns: <QueryColumn>[
          _column('group', 'Group', 'text'),
          QueryColumn(
            id: 'items',
            name: 'Items',
            logicalType: 'integer',
            nullable: true,
          ),
        ],
        rows: <List<TypedValue>>[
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

      final empty = _batch(
        <QueryColumn>[
          _column('group', 'Group', 'text'),
          QueryColumn(
            id: 'items',
            name: 'Items',
            logicalType: 'integer',
            nullable: true,
          ),
        ],
        <List<TypedValue>>[],
      );
      final emptyGlobal = _value(
        GroupJoinAdvancedOperators.group(
          empty,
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
      expect(emptyGlobal.rows, <List<TypedValue>>[
        <TypedValue>[const IntegerValue(0)],
      ]);
    });

    test('append preserves source order, warnings, and partial state', () {
      final first = QueryBatch(
        columns: <QueryColumn>[_column('id', 'ID', 'integer')],
        rows: <List<TypedValue>>[
          <TypedValue>[const IntegerValue(2)],
        ],
        warnings: const <String>['first source warning'],
      );
      final second = QueryBatch(
        columns: <QueryColumn>[_column('id', 'ID', 'integer')],
        rows: <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1)],
        ],
        partial: true,
        warnings: const <String>['second source warning'],
      );

      final output = _value(
        AppendAdvancedOperator.append(
          AppendSpec(inputs: <QueryBatch>[first, second]),
          _context(),
        ),
      );
      expect(output.rows, <List<TypedValue>>[
        <TypedValue>[const IntegerValue(2)],
        <TypedValue>[const IntegerValue(1)],
      ]);
      expect(output.warnings, <String>[
        'first source warning',
        'second source warning',
      ]);
      expect(output.partial, isTrue);
    });
  });
}
