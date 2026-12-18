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
