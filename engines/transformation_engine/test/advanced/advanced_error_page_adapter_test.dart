import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_error_page_support.dart';
import 'package:dashboard_transformation_engine/src/advanced/advanced_structured_operator_adapter.dart';
import 'package:test/test.dart';

QueryColumn _column(
  String id,
  String name,
  String type, {
  bool nullable = false,
}) => QueryColumn(id: id, name: name, logicalType: type, nullable: nullable);

AdvancedErrorPage _page(
  List<QueryColumn> columns,
  List<List<TypedValue>> rows, {
  List<AdvancedCellIssue> issues = const <AdvancedCellIssue>[],
  bool partial = false,
}) => (
  batch: QueryBatch(columns: columns, rows: rows, partial: partial),
  issues: issues,
);

OperationContext _context() => OperationContext(
  correlationId: 'd04-error-page-fixture',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  budget: ExecutionBudget(
    maxRows: 100,
    maxBytes: 100000,
    timeout: const Duration(seconds: 5),
    maxConcurrency: 1,
  ),
);

TransformStep _step(String operator, [Map<String, TransformArgument>? args]) =>
    TransformStep.structured(
      id: 'step-1',
      operator: operator,
      structuredArgs: args ?? const <String, TransformArgument>{},
      inputRefs: const <TransformInputRef>[],
    );

String _failureCode(EngineResult<AdvancedErrorPage> result) {
  expect(result, isA<EngineFailed<AdvancedErrorPage>>());
  return (result as EngineFailed<AdvancedErrorPage>).failure.code;
}

AdvancedErrorPage _success(EngineResult<AdvancedErrorPage> result) {
  expect(result, isA<EngineSuccess<AdvancedErrorPage>>());
  return (result as EngineSuccess<AdvancedErrorPage>).value;
}

void main() {
  test('structured pivot decodes declared values in caller order', () {
    final step = _step('pivot', <String, TransformArgument>{
      'keyColumnIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('key')),
      ]),
      'pivotColumnId': const ScalarTransformArgument(TextValue('period')),
      'valueColumnId': const ScalarTransformArgument(TextValue('value')),
      'maxPivotColumns': const ScalarTransformArgument(IntegerValue(2)),
      'aggregate': const ScalarTransformArgument(NullValue()),
      'pivotValues': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('Feb')),
        ScalarTransformArgument(TextValue('Jan')),
      ]),
    });
    final input = _page(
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

    final output = _success(
      AdvancedStructuredOperatorAdapter.handle(
        step,
        <AdvancedErrorPage>[input],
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

  test('structured pivot keeps dynamic discovery when pivot values are absent', () {
    final step = _step('pivot', <String, TransformArgument>{
      'keyColumnIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('key')),
      ]),
      'pivotColumnId': const ScalarTransformArgument(TextValue('period')),
      'valueColumnId': const ScalarTransformArgument(TextValue('value')),
      'maxPivotColumns': const ScalarTransformArgument(IntegerValue(2)),
      'aggregate': const ScalarTransformArgument(NullValue()),
    });
    final input = _page(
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

    final output = _success(
      AdvancedStructuredOperatorAdapter.handle(
        step,
        <AdvancedErrorPage>[input],
        _context(),
      ),
    );
    expect(output.batch.columns.map((column) => column.name).toList(), <String>[
      'Key',
      'Period=Feb',
      'Period=Jan',
    ]);
  });

  test('structured join rejects the unsupported full join kind', () {
    final step = _step('nestedJoin', <String, TransformArgument>{
      'leftKeyIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('left-key')),
      ]),
      'rightKeyIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('right-key')),
      ]),
      'kind': const ScalarTransformArgument(TextValue('full')),
      'maxOutputRows': const ScalarTransformArgument(IntegerValue(10)),
      'maxFanoutPerLeftRow': const ScalarTransformArgument(IntegerValue(10)),
      'nullsEqual': const ScalarTransformArgument(BooleanValue(false)),
      'rightNamePrefix': const ScalarTransformArgument(TextValue('right.')),
    });

    expect(
      _failureCode(
        AdvancedStructuredOperatorAdapter.handle(
          step,
          <AdvancedErrorPage>[
            _page(<QueryColumn>[_column('left-key', 'Key', 'integer')], const []),
            _page(
              <QueryColumn>[_column('right-key', 'Key', 'integer')],
              const [],
            ),
          ],
          _context(),
        ),
      ),
      'transform.operator_unsupported',
    );
  });

  test('append preserves masked issues, row offsets, and partial state', () {
    final columns = <QueryColumn>[
      _column('id', 'ID', 'integer'),
      _column('name', 'Name', 'text'),
    ];
    final left = _page(
      columns,
      <List<TypedValue>>[
        <TypedValue>[const IntegerValue(1), const NullValue()],
      ],
      issues: const <AdvancedCellIssue>[
        (rowIndex: 0, columnId: 'name', code: 'operator.error'),
      ],
      partial: true,
    );
    final right = _page(
      columns,
      <List<TypedValue>>[
        <TypedValue>[const IntegerValue(2), const NullValue()],
      ],
      issues: const <AdvancedCellIssue>[
        (rowIndex: 0, columnId: 'name', code: 'conversion.invalid'),
      ],
    );

    final output = _success(
      AdvancedStructuredOperatorAdapter.handle(
        _step('append'),
        <AdvancedErrorPage>[left, right],
        _context(),
      ),
    );

    expect(output.issues, const <AdvancedCellIssue>[
      (rowIndex: 0, columnId: 'name', code: 'operator.error'),
      (rowIndex: 1, columnId: 'name', code: 'conversion.invalid'),
    ]);
    expect(output.batch.rows[0][1], isA<NullValue>());
    expect(output.batch.rows[1][1], isA<NullValue>());
    expect(output.batch.partial, isTrue);
  });

  test('join remaps issues through duplicate fanout and output column IDs', () {
    final left = _page(
      <QueryColumn>[
        _column('left-key', 'Key', 'integer'),
        _column('left-label', 'Label', 'text'),
      ],
      <List<TypedValue>>[
        <TypedValue>[const IntegerValue(1), const NullValue()],
      ],
      issues: const <AdvancedCellIssue>[
        (rowIndex: 0, columnId: 'left-label', code: 'operator.error'),
      ],
    );
    final right = _page(
      <QueryColumn>[
        _column('right-key', 'Key', 'integer'),
        _column('right-label', 'Label', 'text'),
      ],
      <List<TypedValue>>[
        <TypedValue>[const IntegerValue(1), const NullValue()],
        <TypedValue>[const IntegerValue(1), const NullValue()],
      ],
      issues: const <AdvancedCellIssue>[
        (rowIndex: 0, columnId: 'right-label', code: 'conversion.overflow'),
        (rowIndex: 1, columnId: 'right-label', code: 'conversion.overflow'),
      ],
    );
    final step = _step('nestedJoin', <String, TransformArgument>{
      'leftKeyIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('left-key')),
      ]),
      'rightKeyIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('right-key')),
      ]),
      'kind': const ScalarTransformArgument(TextValue('inner')),
      'maxOutputRows': const ScalarTransformArgument(IntegerValue(10)),
      'maxFanoutPerLeftRow': const ScalarTransformArgument(IntegerValue(10)),
      'nullsEqual': const ScalarTransformArgument(BooleanValue(false)),
      'rightNamePrefix': const ScalarTransformArgument(TextValue('right.')),
    });

    final output = _success(
      AdvancedStructuredOperatorAdapter.handle(step, <AdvancedErrorPage>[
        left,
        right,
      ], _context()),
    );

    expect(output.batch.rows, hasLength(2));
    expect(output.issues, const <AdvancedCellIssue>[
      (rowIndex: 0, columnId: 'left-label', code: 'operator.error'),
      (
        rowIndex: 0,
        columnId: 'join:right:right-label',
        code: 'conversion.overflow',
      ),
      (rowIndex: 1, columnId: 'left-label', code: 'operator.error'),
      (
        rowIndex: 1,
        columnId: 'join:right:right-label',
        code: 'conversion.overflow',
      ),
    ]);
    expect(output.batch.rows[0][1], isA<NullValue>());
    expect(output.batch.rows[0][3], isA<NullValue>());
    expect(output.batch.rows[1][1], isA<NullValue>());
    expect(output.batch.rows[1][3], isA<NullValue>());
  });

  test('issue in a selected key fails closed instead of joining the mask', () {
    final left = _page(
      <QueryColumn>[_column('key', 'Key', 'integer')],
      <List<TypedValue>>[
        <TypedValue>[const NullValue()],
      ],
      issues: const <AdvancedCellIssue>[
        (rowIndex: 0, columnId: 'key', code: 'conversion.invalid'),
      ],
    );
    final right = _page(
      <QueryColumn>[_column('right-key', 'Key', 'integer')],
      <List<TypedValue>>[
        <TypedValue>[const IntegerValue(1)],
      ],
    );
    final step = _step('nestedJoin', <String, TransformArgument>{
      'leftKeyIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('key')),
      ]),
      'rightKeyIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('right-key')),
      ]),
      'kind': const ScalarTransformArgument(TextValue('inner')),
      'maxOutputRows': const ScalarTransformArgument(IntegerValue(10)),
      'maxFanoutPerLeftRow': const ScalarTransformArgument(IntegerValue(10)),
      'nullsEqual': const ScalarTransformArgument(BooleanValue(false)),
      'rightNamePrefix': const ScalarTransformArgument(TextValue('right.')),
    });

    expect(
      _failureCode(
        AdvancedStructuredOperatorAdapter.handle(step, <AdvancedErrorPage>[
          left,
          right,
        ], _context()),
      ),
      'transform.error_side_channel_required',
    );
  });

  test('split distinguishes actual null from a masked error cell', () {
    final args = <String, TransformArgument>{
      'sourceColumnId': ScalarTransformArgument(TextValue('source')),
      'delimiter': ScalarTransformArgument(TextValue('|')),
      'outputs': ListTransformArgument(<TransformArgument>[
        RecordTransformArgument(<String, TransformArgument>{
          'id': const ScalarTransformArgument(TextValue('first')),
          'name': const ScalarTransformArgument(TextValue('First')),
          'logicalType': const ScalarTransformArgument(TextValue('text')),
          'nullable': const ScalarTransformArgument(BooleanValue(true)),
        }),
      ]),
      'missingPart': ScalarTransformArgument(TextValue('nullValue')),
      'trimWhitespace': ScalarTransformArgument(BooleanValue(false)),
      'removeSource': ScalarTransformArgument(BooleanValue(false)),
      'remainderOutputIndex': ScalarTransformArgument(NullValue()),
    };
    final actualNull = _page(
      <QueryColumn>[_column('source', 'Source', 'text', nullable: true)],
      <List<TypedValue>>[
        <TypedValue>[const NullValue()],
      ],
    );
    final output = _success(
      AdvancedStructuredOperatorAdapter.handle(
        _step('splitColumn', args),
        <AdvancedErrorPage>[actualNull],
        _context(),
      ),
    );
    expect(output.issues, isEmpty);

    final maskedError = _page(
      <QueryColumn>[_column('source', 'Source', 'text')],
      <List<TypedValue>>[
        <TypedValue>[const NullValue()],
      ],
      issues: const <AdvancedCellIssue>[
        (rowIndex: 0, columnId: 'source', code: 'operator.error'),
      ],
    );
    expect(
      _failureCode(
        AdvancedStructuredOperatorAdapter.handle(
          _step('splitColumn', args),
          <AdvancedErrorPage>[maskedError],
          _context(),
        ),
      ),
      'transform.error_side_channel_required',
    );
  });

  test('overflow and duplicate issue coordinates fail typed', () {
    final page = _page(
      <QueryColumn>[_column('value', 'Value', 'text')],
      <List<TypedValue>>[
        <TypedValue>[const NullValue()],
      ],
      issues: List<AdvancedCellIssue>.generate(
        AdvancedErrorPageSupport.maxIssuesPerPage + 1,
        (index) => (
          rowIndex: 0,
          columnId: 'value',
          code: index.isEven ? 'operator.error' : 'conversion.invalid',
        ),
      ),
    );
    expect(
      _failureCode(
        AdvancedStructuredOperatorAdapter.handle(
          _step('append'),
          <AdvancedErrorPage>[page, page],
          _context(),
        ),
      ),
      'transform.error_issue_limit',
    );

    final duplicate = _page(
      <QueryColumn>[_column('value', 'Value', 'text')],
      <List<TypedValue>>[
        <TypedValue>[const NullValue()],
      ],
      issues: const <AdvancedCellIssue>[
        (rowIndex: 0, columnId: 'value', code: 'operator.error'),
        (rowIndex: 0, columnId: 'value', code: 'conversion.invalid'),
      ],
    );
    expect(
      _failureCode(
        AdvancedStructuredOperatorAdapter.handle(
          _step('append'),
          <AdvancedErrorPage>[duplicate, duplicate],
          _context(),
        ),
      ),
      'transform.error_page_invalid_issue',
    );
  });
}
