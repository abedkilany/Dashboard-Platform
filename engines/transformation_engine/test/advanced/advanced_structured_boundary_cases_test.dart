import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_error_page_support.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_structured_operator_adapter.dart';
import 'package:test/test.dart';

QueryColumn _column(String id, String name, String type) =>
    QueryColumn(id: id, name: name, logicalType: type, nullable: false);

AdvancedErrorPage _page(
  List<QueryColumn> columns,
  List<List<TypedValue>> rows,
) => (
  batch: QueryBatch(partial: false, columns: columns, rows: rows),
  issues: const [],
);

OperationContext _context() => OperationContext(
  correlationId: 'structured-boundary-fixture',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  budget: ExecutionBudget(
    maxRows: 100,
    maxBytes: 100000,
    timeout: const Duration(seconds: 5),
    maxConcurrency: 1,
  ),
);

TransformStep _step(String operator, Map<String, TransformArgument> args) =>
    TransformStep.structured(
      id: 'step-1',
      operator: operator,
      structuredArgs: args,
      inputRefs: const <TransformInputRef>[],
    );

AdvancedErrorPage _success(EngineResult<AdvancedErrorPage> result) {
  expect(result, isA<EngineSuccess<AdvancedErrorPage>>());
  return (result as EngineSuccess<AdvancedErrorPage>).value;
}

Map<String, TransformArgument> _pivotArgs({bool declared = false}) => {
  'keyColumnIds': ListTransformArgument(const <TransformArgument>[
    ScalarTransformArgument(TextValue('key')),
  ]),
  'pivotColumnId': const ScalarTransformArgument(TextValue('period')),
  'valueColumnId': const ScalarTransformArgument(TextValue('value')),
  'maxPivotColumns': const ScalarTransformArgument(IntegerValue(2)),
  'aggregate': const ScalarTransformArgument(NullValue()),
  if (declared)
    'pivotValues': ListTransformArgument(const <TransformArgument>[
      ScalarTransformArgument(TextValue('Feb')),
      ScalarTransformArgument(TextValue('Jan')),
    ]),
};

AdvancedErrorPage _pivotInput() => _page(
  <QueryColumn>[
    _column('key', 'Key', 'text'),
    _column('period', 'Period', 'text'),
    _column('value', 'Value', 'integer'),
  ],
  <List<TypedValue>>[
    <TypedValue>[
      const TextValue('North'),
      const TextValue('Jan'),
      const IntegerValue(1),
    ],
    <TypedValue>[
      const TextValue('North'),
      const TextValue('Feb'),
      const IntegerValue(2),
    ],
  ],
);

void main() {
  test('structured pivot decodes declared values in caller order', () {
    final output = _success(
      AdvancedStructuredOperatorAdapter.handle(
        _step('pivot', _pivotArgs(declared: true)),
        <AdvancedErrorPage>[_pivotInput()],
        _context(),
      ),
    );
    expect(output.batch.columns.map((column) => column.name).toList(), <String>[
      'Key',
      'Period=Feb',
      'Period=Jan',
    ]);
    expect(output.batch.rows.single, <TypedValue>[
      const TextValue('North'),
      const IntegerValue(2),
      const IntegerValue(1),
    ]);
  });

  test('structured pivot retains dynamic discovery when values are absent', () {
    final output = _success(
      AdvancedStructuredOperatorAdapter.handle(
        _step('pivot', _pivotArgs()),
        <AdvancedErrorPage>[_pivotInput()],
        _context(),
      ),
    );
    expect(output.batch.columns.map((column) => column.name).toList(), <String>[
      'Key',
      'Period=Feb',
      'Period=Jan',
    ]);
  });

  test('outer joins retain right-only rows and remap cell issues', () {
    for (final kind in ['full', 'right']) {
      final step = _step('nestedJoin', <String, TransformArgument>{
        'leftKeyIds': ListTransformArgument(const <TransformArgument>[
          ScalarTransformArgument(TextValue('left-key')),
        ]),
        'rightKeyIds': ListTransformArgument(const <TransformArgument>[
          ScalarTransformArgument(TextValue('right-key')),
        ]),
        'kind': ScalarTransformArgument(TextValue(kind)),
        'maxOutputRows': const ScalarTransformArgument(IntegerValue(10)),
        'maxFanoutPerLeftRow': const ScalarTransformArgument(IntegerValue(10)),
        'nullsEqual': const ScalarTransformArgument(BooleanValue(false)),
        'rightNamePrefix': const ScalarTransformArgument(TextValue('right.')),
      });
      final output = _success(
        AdvancedStructuredOperatorAdapter.handle(step, <AdvancedErrorPage>[
          _page(
            [_column('left-key', 'Key', 'integer')],
            const [
              [IntegerValue(1)],
              [IntegerValue(2)],
            ],
          ),
          (
            batch: QueryBatch(
              partial: false,
              columns: [
                _column('right-key', 'Key', 'integer'),
                QueryColumn(
                  id: 'right-value',
                  name: 'Value',
                  logicalType: 'text',
                  nullable: true,
                ),
              ],
              rows: const [
                [IntegerValue(2), TextValue('match')],
                [IntegerValue(3), NullValue()],
              ],
            ),
            issues: const [
              (
                rowIndex: 1,
                columnId: 'right-value',
                code: 'conversion.invalid',
              ),
            ],
          ),
        ], _context()),
      );
      expect(output.batch.rows, [
        if (kind == 'full') const [IntegerValue(1), NullValue(), NullValue()],
        const [IntegerValue(2), IntegerValue(2), TextValue('match')],
        const [NullValue(), IntegerValue(3), NullValue()],
      ]);
      expect(output.issues.single.rowIndex, output.batch.rows.length - 1);
      expect(output.issues.single.columnId, output.batch.columns.last.id);
    }
  });
}
