import 'package:dashboard_contracts/dashboard_contracts.dart';

const integerColumn = <QueryColumn>[
  QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
];

const integerRows = <List<TypedValue>>[
  <TypedValue>[IntegerValue(1)],
];

QueryBatch batch({
  required List<QueryColumn> columns,
  required List<List<TypedValue>> rows,
  bool partial = false,
}) => QueryBatch(columns: columns, rows: rows, partial: partial);

OperationContext context({CancellationToken? cancellation}) =>
    OperationContext(
      correlationId: 'synthetic',
      cancellation: cancellation ?? CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      budget: const ExecutionBudget(
        maxRows: 100,
        maxBytes: 16_384,
        timeout: Duration(seconds: 1),
        maxConcurrency: 1,
      ),
    );
