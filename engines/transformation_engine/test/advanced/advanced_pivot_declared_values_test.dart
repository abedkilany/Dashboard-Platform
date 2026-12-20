import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_transformations.dart';
import 'package:test/test.dart';

QueryColumn _column(
  String id,
  String name,
  String type, {
  bool nullable = true,
}) => QueryColumn(id: id, name: name, logicalType: type, nullable: nullable);

QueryBatch _batch(List<QueryColumn> columns, List<List<TypedValue>> rows) =>
    QueryBatch(columns: columns, rows: rows, partial: false);

OperationContext _context() => OperationContext(
  correlationId: 'declared-pivot-fixture',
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
  test('declared pivot values preserve order and create sparse columns', () {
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
    expect(output.rows.single, <TypedValue>[
      const TextValue('North'),
      const IntegerValue(2),
      const IntegerValue(1),
      const NullValue(),
    ]);
  });

  test(
    'declared pivot values validate type, uniqueness, cap and membership',
    () {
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
      String failure(List<TypedValue> values) => _failureCode(
        PivotAdvancedOperators.pivot(input, spec(values), _context()),
      );

      expect(
        failure(const <TypedValue>[TextValue('Feb'), TextValue('Feb')]),
        'D04_ARGUMENT_INVALID',
      );
      expect(failure(const <TypedValue>[IntegerValue(2)]), 'D04_TYPE_MISMATCH');
      expect(
        failure(const <TypedValue>[
          TextValue('A'),
          TextValue('B'),
          TextValue('C'),
          TextValue('D'),
        ]),
        'D04_PIVOT_COLUMN_LIMIT',
      );
      expect(
        failure(const <TypedValue>[TextValue('Jan')]),
        'D04_PIVOT_VALUE_UNDECLARED',
      );
    },
  );

  test('declared null pivot category is allowed for a nullable column', () {
    final input = _batch(
      <QueryColumn>[
        _column('key', 'Key', 'text'),
        _column('period', 'Period', 'text', nullable: true),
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
          pivotValues: <TypedValue>[NullValue(), TextValue('Jan')],
        ),
        _context(),
      ),
    );
    expect(output.columns.map((column) => column.name).toList(), <String>[
      'Key',
      'Period=(null)',
      'Period=Jan',
    ]);
    expect(output.rows.single, <TypedValue>[
      const TextValue('North'),
      const IntegerValue(7),
      const NullValue(),
    ]);
  });

  test(
    'declared pivot categories use the requested duplicate-cell aggregate',
    () {
      final input = _batch(
        <QueryColumn>[
          _column('key', 'Key', 'text'),
          _column('period', 'Period', 'text'),
          _column('value', 'Value', 'decimal'),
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
      final output = _value(
        PivotAdvancedOperators.pivot(
          input,
          const PivotSpec(
            keyColumnIds: <String>['key'],
            pivotColumnId: 'period',
            valueColumnId: 'value',
            maxPivotColumns: 1,
            aggregate: 'sum',
            pivotValues: <TypedValue>[TextValue('Jan')],
          ),
          _context(),
        ),
      );
      expect(output.rows.single.last, const DecimalValue('0.3'));
    },
  );
}
