import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_transformations.dart';
import 'package:test/test.dart';

QueryColumn _column(String id, String name, String type) =>
    QueryColumn(id: id, name: name, logicalType: type);

QueryBatch _batch(List<QueryColumn> columns, List<List<TypedValue>> rows) =>
    QueryBatch(columns: columns, rows: rows, partial: false);

OperationContext _context() => OperationContext(
  correlationId: 'advanced-boundary-fixture',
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
  test('split remainder captures the overflow suffix', () {
    final input = _batch(
      <QueryColumn>[_column('source', 'Source', 'text')],
      <List<TypedValue>>[
        <TypedValue>[const TextValue('a|b|c|d')],
      ],
    );
    final output = _value(
      SplitAdvancedOperator.splitColumn(
        input,
        const SplitColumnSpec(
          sourceColumnId: 'source',
          delimiter: '|',
          outputs: <OutputColumnSpec>[
            OutputColumnSpec(id: 'first', name: 'First', logicalType: 'text'),
            OutputColumnSpec(id: 'rest', name: 'Rest', logicalType: 'text'),
          ],
          remainderOutputIndex: 1,
        ),
        _context(),
      ),
    );
    expect(output.rows.single, <TypedValue>[
      const TextValue('a'),
      const TextValue('b|c|d'),
    ]);
  });

  test('split rejects an empty delimiter', () {
    final input = _batch(
      <QueryColumn>[_column('source', 'Source', 'text')],
      <List<TypedValue>>[
        <TypedValue>[const TextValue('value')],
      ],
    );
    expect(
      _failureCode(
        SplitAdvancedOperator.splitColumn(
          input,
          const SplitColumnSpec(
            sourceColumnId: 'source',
            delimiter: '',
            outputs: <OutputColumnSpec>[
              OutputColumnSpec(id: 'part', name: 'Part', logicalType: 'text'),
            ],
          ),
          _context(),
        ),
      ),
      'D04_ARGUMENT_INVALID',
    );
  });

  test('combine rejects a missing selected column', () {
    final input = _batch(
      <QueryColumn>[_column('present', 'Present', 'text')],
      <List<TypedValue>>[
        <TypedValue>[const TextValue('value')],
      ],
    );
    expect(
      _failureCode(
        BasicAdvancedOperators.combineColumns(
          input,
          const CombineColumnsSpec(
            sourceColumnIds: <String>['missing'],
            output: OutputColumnSpec(
              id: 'combined',
              name: 'Combined',
              logicalType: 'text',
            ),
            delimiter: '|',
          ),
          _context(),
        ),
      ),
      'D04_COLUMN_MISSING',
    );
  });

  test('replace follows the declared text comparison mode', () {
    final input = _batch(
      <QueryColumn>[_column('status', 'Status', 'text')],
      <List<TypedValue>>[
        <TypedValue>[const TextValue('OPEN')],
        <TypedValue>[const TextValue('Open')],
      ],
    );
    QueryBatch replace(TextComparison comparison) =>
        _value(
          BasicAdvancedOperators.replaceValue(
            input,
            ReplaceValueSpec(
              columnId: 'status',
              match: const TextValue('open'),
              replacement: const TextValue('Closed'),
              textComparison: comparison,
            ),
            _context(),
          ),
        );
    expect(
      replace(TextComparison.ordinal).rows.map((row) => row.single).toList(),
      <TypedValue>[const TextValue('OPEN'), const TextValue('Open')],
    );
    expect(
      replace(TextComparison.caseInsensitive)
          .rows
          .map((row) => row.single)
          .toList(),
      <TypedValue>[const TextValue('Closed'), const TextValue('Closed')],
    );
  });
}
