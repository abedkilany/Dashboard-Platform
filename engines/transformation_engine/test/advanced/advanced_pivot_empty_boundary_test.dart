import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_transformations.dart';
import 'package:test/test.dart';

QueryColumn _column(String id, String name, String type) =>
    QueryColumn(id: id, name: name, logicalType: type);

QueryBatch _value(EngineResult<QueryBatch> result) {
  expect(result, isA<EngineSuccess<QueryBatch>>());
  return (result as EngineSuccess<QueryBatch>).value;
}

OperationContext _context() => OperationContext(
  correlationId: 'empty-pivot-fixture',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  budget: ExecutionBudget(
    maxRows: 100,
    maxBytes: 100000,
    timeout: const Duration(seconds: 5),
    maxConcurrency: 1,
  ),
);

void main() {
  test('empty pivot and null-omitting unpivot retain their schemas', () {
    final pivoted = _value(
      PivotAdvancedOperators.pivot(
        QueryBatch(
          partial: false,
          columns: <QueryColumn>[
            _column('key', 'Key', 'text'),
            _column('period', 'Period', 'text'),
            _column('value', 'Value', 'integer'),
          ],
          rows: <List<TypedValue>>[],
        ),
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

    final unpivoted = _value(
      UnpivotAdvancedOperator.unpivot(
        QueryBatch(
          partial: false,
          columns: <QueryColumn>[
            _column('key', 'Key', 'text'),
            _column('a', 'A', 'integer'),
            _column('b', 'B', 'integer'),
          ],
          rows: <List<TypedValue>>[
            <TypedValue>[
              const TextValue('row'),
              const NullValue(),
              const NullValue(),
            ],
          ],
        ),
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
}
