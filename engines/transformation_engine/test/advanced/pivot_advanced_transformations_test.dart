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
  group('pivot and unpivot', () {
    test('pivot rejects ambiguous cells unless an aggregate is declared', () {
      final input = _batch(
        <QueryColumn>[
          _column('region', 'Region', 'text'),
          _column('month', 'Month', 'text'),
          _column('amount', 'Amount', 'decimal'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const TextValue('North'),
            const TextValue('Jan'),
            const DecimalValue('0.1'),
          ],
          <TypedValue>[
            const TextValue('North'),
            const TextValue('Jan'),
            const DecimalValue('0.2'),
          ],
        ],
      );
      const spec = PivotSpec(
        keyColumnIds: <String>['region'],
        pivotColumnId: 'month',
        valueColumnId: 'amount',
        maxPivotColumns: 4,
      );
      expect(
        _failureCode(PivotAdvancedOperators.pivot(input, spec, _context())),
        'D04_PIVOT_DUPLICATE_CELL',
      );
      final summed = _value(
        PivotAdvancedOperators.pivot(
          input,
          const PivotSpec(
            keyColumnIds: <String>['region'],
            pivotColumnId: 'month',
            valueColumnId: 'amount',
            maxPivotColumns: 4,
            aggregate: 'sum',
            pivotValues: <TypedValue>[const TextValue('Jan')],
          ),
          _context(),
        ),
      );
      expect(_describe(summed.rows.single.last), 'decimal:0.3');
    });

    test('unpivot preserves typed nulls and bounds fanout', () {
      final input = _batch(
        <QueryColumn>[
          _column('region', 'Region', 'text'),
          _column('jan', 'Jan', 'integer'),
          _column('feb', 'Feb', 'integer'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const TextValue('North'),
            const IntegerValue(2),
            const NullValue(),
          ],
        ],
      );
      final output = _value(
        UnpivotAdvancedOperator.unpivot(
          input,
          const UnpivotSpec(
            keyColumnIds: <String>['region'],
            valueColumnIds: <String>['jan', 'feb'],
            attributeOutput: OutputColumnSpec(
              id: 'period',
              name: 'Period',
              logicalType: 'text',
            ),
            valueOutput: OutputColumnSpec(
              id: 'value',
              name: 'Value',
              logicalType: 'integer',
            ),
          ),
          _context(),
        ),
      );
      expect(
        output.rows.map((row) => row.map(_describe).toList()).toList(),
        <List<String>>[
          <String>['text:North', 'text:Jan', 'int:2'],
          <String>['text:North', 'text:Feb', 'null'],
        ],
      );
      expect(
        _failureCode(
          UnpivotAdvancedOperator.unpivot(
            input,
            const UnpivotSpec(
              keyColumnIds: <String>['region'],
              valueColumnIds: <String>['jan', 'feb'],
              attributeOutput: OutputColumnSpec(
                id: 'period',
                name: 'Period',
                logicalType: 'text',
              ),
              valueOutput: OutputColumnSpec(
                id: 'value',
                name: 'Value',
                logicalType: 'integer',
              ),
            ),
            _context(maxRows: 1),
          ),
        ),
        'D04_BUDGET_EXCEEDED',
      );
    });

    test(
      'pivot sorts typed values and preserves missing cells as null',
      () {
        final input = _batch(
          <QueryColumn>[
            _column('region', 'Region', 'text'),
            _column('period', 'Period', 'integer'),
            _column('amount', 'Amount', 'integer'),
          ],
          <List<TypedValue>>[
            <TypedValue>[
              const TextValue('South'),
              const IntegerValue(2),
              const IntegerValue(20),
            ],
            <TypedValue>[
              const TextValue('North'),
              const IntegerValue(1),
              const IntegerValue(10),
            ],
          ],
        );
        final output = _value(
          PivotAdvancedOperators.pivot(
            input,
            const PivotSpec(
              keyColumnIds: <String>['region'],
              pivotColumnId: 'period',
              valueColumnId: 'amount',
              maxPivotColumns: 2,
            ),
            _context(),
          ),
        );

        expect(
          output.rows.map((row) => row.map(_describe).toList()).toList(),
          <List<String>>[
            <String>['text:North', 'int:10', 'null'],
            <String>['text:South', 'null', 'int:20'],
          ],
        );
        expect(output.columns[1].name, 'Period=1');
        expect(output.columns[2].name, 'Period=2');
        expect(output.columns[1].id, isNot(output.columns[2].id));
      },
    );

    test('pivot preserves declared category order and emits sparse columns', () {
      final input = _batch(
        <QueryColumn>[
          _column('key', 'Key', 'text'),
          _column('period', 'Period', 'text'),
          _column('value', 'Value', 'integer'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const TextValue('North'),
            const TextValue('Feb'),
            const IntegerValue(2),
          ],
          <TypedValue>[
            const TextValue('North'),
            const TextValue('Jan'),
            const IntegerValue(1),
          ],
        ],
      );
      final output = _value(
        PivotAdvancedOperators.pivot(
          input,
          const PivotSpec(
            keyColumnIds: <String>['key'],
            pivotColumnId: 'period',
            valueColumnId: 'value',
            maxPivotColumns: 3,
            pivotValues: <TypedValue>[
              TextValue('Feb'),
              TextValue('Jan'),
              TextValue('Mar'),
            ],
          ),
          _context(),
        ),
      );
      expect(output.columns.map((column) => column.name).toList(), <String>[
        'Key',
        'Period=Feb',
        'Period=Jan',
        'Period=Mar',
      ]);
      expect(output.rows.single.map(_describe).toList(), <String>[
        'text:North',
        'int:2',
        'int:1',
        'null',
      ]);
    });

    test('pivot validates declared values and undeclared input categories', () {
      final input = _batch(
        <QueryColumn>[
          _column('key', 'Key', 'text'),
          _column('period', 'Period', 'text'),
          _column('value', 'Value', 'integer'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const TextValue('North'),
            const TextValue('Feb'),
            const IntegerValue(2),
          ],
        ],
      );
      PivotSpec spec(List<TypedValue> values) => PivotSpec(
        keyColumnIds: const <String>['key'],
        pivotColumnId: 'period',
        valueColumnId: 'value',
        maxPivotColumns: 3,
        pivotValues: values,
      );

      expect(
        _failureCode(
          PivotAdvancedOperators.pivot(
            input,
            spec(const <TypedValue>[
              TextValue('Feb'),
              TextValue('Feb'),
            ]),
            _context(),
          ),
        ),
        'D04_ARGUMENT_INVALID',
      );
      expect(
        _failureCode(
          PivotAdvancedOperators.pivot(
            input,
            spec(const <TypedValue>[IntegerValue(2)]),
            _context(),
          ),
        ),
        'D04_TYPE_MISMATCH',
      );
      expect(
        _failureCode(
          PivotAdvancedOperators.pivot(
            input,
            spec(const <TypedValue>[
              TextValue('A'),
              TextValue('B'),
              TextValue('C'),
              TextValue('D'),
            ]),
            _context(),
          ),
        ),
        'D04_PIVOT_COLUMN_LIMIT',
      );
      expect(
        _failureCode(
          PivotAdvancedOperators.pivot(
            input,
            spec(const <TypedValue>[TextValue('Jan')]),
            _context(),
          ),
        ),
        'D04_PIVOT_VALUE_UNDECLARED',
      );
    });

    test('pivot supports a declared null category on a nullable column', () {
      final input = _batch(
        <QueryColumn>[
          _column('key', 'Key', 'text'),
          QueryColumn(
            id: 'period',
            name: 'Period',
            logicalType: 'text',
            nullable: true,
          ),
          _column('value', 'Value', 'integer'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const TextValue('North'),
            const NullValue(),
            const IntegerValue(7),
          ],
        ],
      );
      final output = _value(
        PivotAdvancedOperators.pivot(
          input,
          const PivotSpec(
            keyColumnIds: <String>['key'],
            pivotColumnId: 'period',
            valueColumnId: 'value',
            maxPivotColumns: 2,
            pivotValues: <TypedValue>[
              NullValue(),
              TextValue('Jan'),
            ],
          ),
          _context(),
        ),
      );
      expect(output.columns.map((column) => column.name).toList(), <String>[
        'Key',
        'Period=(null)',
        'Period=Jan',
      ]);
      expect(output.rows.single.map(_describe).toList(), <String>[
        'text:North',
        'int:7',
        'null',
      ]);
    });

    test('pivot rejects untyped aggregates and enforces output column cap', () {
      final input = _batch(
        <QueryColumn>[
          _column('key', 'Key', 'text'),
          _column('period', 'Period', 'text'),
          _column('value', 'Value', 'integer'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const TextValue('A'),
            const TextValue('Jan'),
            const IntegerValue(1),
          ],
          <TypedValue>[
            const TextValue('A'),
            const TextValue('Feb'),
            const IntegerValue(2),
          ],
        ],
      );
      expect(
        _failureCode(
          PivotAdvancedOperators.pivot(
            input,
            const PivotSpec(
              keyColumnIds: <String>['key'],
              pivotColumnId: 'period',
              valueColumnId: 'value',
              maxPivotColumns: 4,
              aggregate: 'average',
            ),
            _context(),
          ),
        ),
        'D04_OPERATOR_UNSUPPORTED',
      );
      expect(
        _failureCode(
          PivotAdvancedOperators.pivot(
            input,
            const PivotSpec(
              keyColumnIds: <String>['key'],
              pivotColumnId: 'period',
              valueColumnId: 'value',
              maxPivotColumns: 1,
            ),
            _context(),
          ),
        ),
        'D04_PIVOT_COLUMN_LIMIT',
      );
    });

    test('unpivot can omit null cells and rejects mismatched source types', () {
      final input = _batch(
        <QueryColumn>[
          _column('id', 'ID', 'integer'),
          _column('text', 'Text', 'text'),
          _column('other', 'Other', 'text'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const IntegerValue(1),
            const TextValue('value'),
            const NullValue(),
          ],
        ],
      );
      final output = _value(
        UnpivotAdvancedOperator.unpivot(
          input,
          const UnpivotSpec(
            keyColumnIds: <String>['id'],
            valueColumnIds: <String>['text', 'other'],
            attributeOutput: OutputColumnSpec(
              id: 'attribute',
              name: 'Attribute',
              logicalType: 'text',
            ),
            valueOutput: OutputColumnSpec(
              id: 'value',
              name: 'Value',
              logicalType: 'text',
            ),
            includeNulls: false,
          ),
          _context(),
        ),
      );
      expect(output.rows, <List<TypedValue>>[
        <TypedValue>[
          const IntegerValue(1),
          const TextValue('Text'),
          const TextValue('value'),
        ],
      ]);

      final invalid = _batch(
        <QueryColumn>[
          _column('number', 'Number', 'integer'),
          _column('text', 'Text', 'text'),
        ],
        <List<TypedValue>>[
          <TypedValue>[const IntegerValue(1), const TextValue('value')],
        ],
      );
      expect(
        _failureCode(
          UnpivotAdvancedOperator.unpivot(
            invalid,
            const UnpivotSpec(
              keyColumnIds: <String>[],
              valueColumnIds: <String>['number', 'text'],
              attributeOutput: OutputColumnSpec(
                id: 'attribute',
                name: 'Attribute',
                logicalType: 'text',
              ),
              valueOutput: OutputColumnSpec(
                id: 'value',
                name: 'Value',
                logicalType: 'text',
              ),
            ),
            _context(),
          ),
        ),
        'D04_TYPE_MISMATCH',
      );
    });

    test('pivot and null-omitting unpivot handle empty results', () {
      final pivotInput = _batch(
        <QueryColumn>[
          _column('key', 'Key', 'text'),
          _column('period', 'Period', 'text'),
          _column('value', 'Value', 'integer'),
        ],
        <List<TypedValue>>[],
      );
      final pivoted = _value(
        PivotAdvancedOperators.pivot(
          pivotInput,
          const PivotSpec(
            keyColumnIds: <String>['key'],
            pivotColumnId: 'period',
            valueColumnId: 'value',
            maxPivotColumns: 2,
          ),
          _context(),
        ),
      );
      expect(pivoted.columns.map((column) => column.id).toList(), <String>[
        'key',
      ]);
      expect(pivoted.rows, isEmpty);

      final unpivotInput = _batch(
        <QueryColumn>[
          _column('key', 'Key', 'text'),
          _column('a', 'A', 'integer'),
          _column('b', 'B', 'integer'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const TextValue('row'),
            const NullValue(),
            const NullValue(),
          ],
        ],
      );
      final unpivoted = _value(
        UnpivotAdvancedOperator.unpivot(
          unpivotInput,
          const UnpivotSpec(
            keyColumnIds: <String>['key'],
            valueColumnIds: <String>['a', 'b'],
            attributeOutput: OutputColumnSpec(
              id: 'attribute',
              name: 'Attribute',
              logicalType: 'text',
            ),
            valueOutput: OutputColumnSpec(
              id: 'value-out',
              name: 'Value',
              logicalType: 'integer',
            ),
            includeNulls: false,
          ),
          _context(),
        ),
      );
      expect(unpivoted.rows, isEmpty);
      expect(unpivoted.columns.length, 3);
    });
  });

  test('cancellation is a typed failure and returns no partial result', () {
    final cancellation = CancellationToken()..cancel();
    final input = _batch(
      <QueryColumn>[_column('id', 'ID', 'integer')],
      <List<TypedValue>>[
        <TypedValue>[const IntegerValue(1)],
      ],
    );
    expect(
      _failureCode(
        BasicAdvancedOperators.replaceValue(
          input,
          const ReplaceValueSpec(
            columnId: 'id',
            match: IntegerValue(1),
            replacement: IntegerValue(2),
          ),
          _context(cancellation: cancellation),
        ),
      ),
      'D04_CANCELLED',
    );
  });
}
