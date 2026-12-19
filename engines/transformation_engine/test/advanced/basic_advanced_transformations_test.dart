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
  group('split and combine', () {
    test(
      'split uses explicit missing-part policy and rejects excess parts',
      () {
        final input = _batch(
          <QueryColumn>[_column('address', 'Address', 'text')],
          <List<TypedValue>>[
            <TypedValue>[const TextValue('North|Harbor')],
            <TypedValue>[const TextValue('South')],
          ],
        );
        final split = _value(
          SplitAdvancedOperator.splitColumn(
            input,
            const SplitColumnSpec(
              sourceColumnId: 'address',
              delimiter: '|',
              outputs: <OutputColumnSpec>[
                OutputColumnSpec(
                  id: 'district',
                  name: 'District',
                  logicalType: 'text',
                ),
                OutputColumnSpec(id: 'city', name: 'City', logicalType: 'text'),
              ],
            ),
            _context(),
          ),
        );
        expect(split.rows[0].map(_describe).toList(), <String>[
          'text:North',
          'text:Harbor',
        ]);
        expect(split.rows[1].map(_describe).toList(), <String>[
          'text:South',
          'null',
        ]);

        final extra = _batch(
          <QueryColumn>[_column('address', 'Address', 'text')],
          <List<TypedValue>>[
            <TypedValue>[const TextValue('a|b|c')],
          ],
        );
        expect(
          _failureCode(
            SplitAdvancedOperator.splitColumn(
              extra,
              const SplitColumnSpec(
                sourceColumnId: 'address',
                delimiter: '|',
                outputs: <OutputColumnSpec>[
                  OutputColumnSpec(id: 'one', name: 'One', logicalType: 'text'),
                  OutputColumnSpec(id: 'two', name: 'Two', logicalType: 'text'),
                ],
              ),
              _context(),
            ),
          ),
          'D04_SPLIT_EXTRA_PART',
        );
      },
    );

    test('split sends overflow to the configured remainder output', () {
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
              OutputColumnSpec(
                id: 'rest',
                name: 'Rest',
                logicalType: 'text',
              ),
            ],
            remainderOutputIndex: 1,
          ),
          _context(),
        ),
      );
      expect(output.rows.single.map(_describe).toList(), <String>[
        'text:a',
        'text:b|c|d',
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
                OutputColumnSpec(
                  id: 'part',
                  name: 'Part',
                  logicalType: 'text',
                ),
              ],
            ),
            _context(),
          ),
        ),
        'D04_ARGUMENT_INVALID',
      );
    });

    test('combine distinguishes propagate, empty, and skip null behavior', () {
      final input = _batch(
        <QueryColumn>[
          _column('a', 'A', 'text'),
          _column('b', 'B', 'text'),
          _column('c', 'C', 'text'),
        ],
        <List<TypedValue>>[
          <TypedValue>[
            const TextValue('north'),
            const NullValue(),
            const TextValue(''),
          ],
        ],
      );
      const output = OutputColumnSpec(
        id: 'combined',
        name: 'Combined',
        logicalType: 'text',
      );
      final skip = _value(
        BasicAdvancedOperators.combineColumns(
          input,
          const CombineColumnsSpec(
            sourceColumnIds: <String>['a', 'b', 'c'],
            output: output,
            delimiter: '|',
            nullPolicy: CombineNullPolicy.skip,
          ),
          _context(),
        ),
      );
      expect(_describe(skip.rows.single.last), 'text:north|');
      final propagate = _value(
        BasicAdvancedOperators.combineColumns(
          input,
          const CombineColumnsSpec(
            sourceColumnIds: <String>['a', 'b', 'c'],
            output: output,
            delimiter: '|',
          ),
          _context(),
        ),
      );
      expect(propagate.rows.single.last, isA<NullValue>());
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
  });

  group('replacement and grouping', () {
    test('replace matches null explicitly and preserves nonmatches', () {
      final input = _batch(
        <QueryColumn>[_column('status', 'Status', 'text')],
        <List<TypedValue>>[
          <TypedValue>[const TextValue('Open')],
          <TypedValue>[const TextValue('open')],
          <TypedValue>[const NullValue()],
        ],
      );
      final output = _value(
        BasicAdvancedOperators.replaceValue(
          input,
          const ReplaceValueSpec(
            columnId: 'status',
            match: TextValue('Open'),
            replacement: TextValue('Closed'),
          ),
          _context(),
        ),
      );
      expect(
        output.rows.map((row) => row.map(_describe).toList()).toList(),
        <List<String>>[
          <String>['text:Closed'],
          <String>['text:open'],
          <String>['null'],
        ],
      );
    });

    test('replace applies the declared text comparison mode', () {
      final input = _batch(
        <QueryColumn>[_column('status', 'Status', 'text')],
        <List<TypedValue>>[
          <TypedValue>[const TextValue('OPEN')],
          <TypedValue>[const TextValue('Open')],
        ],
      );
      final ordinal = _value(
        BasicAdvancedOperators.replaceValue(
          input,
          const ReplaceValueSpec(
            columnId: 'status',
            match: TextValue('open'),
            replacement: TextValue('Closed'),
            textComparison: TextComparison.ordinal,
          ),
          _context(),
        ),
      );
      final insensitive = _value(
        BasicAdvancedOperators.replaceValue(
          input,
          const ReplaceValueSpec(
            columnId: 'status',
            match: TextValue('open'),
            replacement: TextValue('Closed'),
            textComparison: TextComparison.caseInsensitive,
          ),
          _context(),
        ),
      );
      expect(ordinal.rows.map((row) => row.single).toList(), <TypedValue>[
        const TextValue('OPEN'),
        const TextValue('Open'),
      ]);
      expect(insensitive.rows.map((row) => row.single).toList(), <TypedValue>[
        const TextValue('Closed'),
        const TextValue('Closed'),
      ]);
    });

    test(
      'group returns deterministic typed null groups and exact decimal sums',
      () {
        final input = _batch(
          <QueryColumn>[
            _column('region', 'Region', 'text'),
            _column('amount', 'Amount', 'decimal'),
          ],
          <List<TypedValue>>[
            <TypedValue>[const TextValue('B'), const DecimalValue('0.2')],
            <TypedValue>[const TextValue('B'), const DecimalValue('0.3')],
            <TypedValue>[const NullValue(), const DecimalValue('0.1')],
            <TypedValue>[const NullValue(), const NullValue()],
          ],
        );
        final output = _value(
          GroupJoinAdvancedOperators.group(
            input,
            const GroupSpec(
              keyColumnIds: <String>['region'],
              aggregates: <GroupAggregateSpec>[
                GroupAggregateSpec(
                  output: OutputColumnSpec(
                    id: 'sum',
                    name: 'Sum',
                    logicalType: 'decimal',
                  ),
                  operation: 'sum',
                  sourceColumnId: 'amount',
                ),
                GroupAggregateSpec(
                  output: OutputColumnSpec(
                    id: 'count',
                    name: 'Count',
                    logicalType: 'integer',
                  ),
                  operation: 'countValues',
                  sourceColumnId: 'amount',
                ),
              ],
            ),
            _context(),
          ),
        );
        expect(
          output.rows.map((row) => row.map(_describe).toList()).toList(),
          <List<String>>[
            <String>['null', 'decimal:0.1', 'int:1'],
            <String>['text:B', 'decimal:0.5', 'int:2'],
          ],
        );
      },
    );
  });
}
