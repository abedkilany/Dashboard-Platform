import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/tabular/matrix_aggregation.dart';
import 'package:dashboard_visualization_engine/src/tabular/matrix_projection.dart';
import 'package:dashboard_visualization_engine/src/tabular/matrix_projection_exception.dart';
import 'package:test/test.dart';

QueryBatch batch({
  bool partial = false,
  bool allNullAmounts = false,
  String? continuation,
  String currency = 'USD',
  bool mixedCurrency = false,
}) {
  return QueryBatch(
    columns: const <QueryColumn>[
      QueryColumn(id: 'region', name: 'Region', logicalType: 'text'),
      QueryColumn(id: 'period', name: 'Period', logicalType: 'text'),
      QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
      QueryColumn(id: 'currency', name: 'Currency', logicalType: 'text'),
    ],
    rows: <List<TypedValue>>[
      <TypedValue>[
        const TextValue('North'),
        const TextValue('A'),
        allNullAmounts ? const NullValue() : const DecimalValue('1.2'),
        TextValue(currency),
      ],
      <TypedValue>[
        const TextValue('North'),
        const TextValue('A'),
        allNullAmounts ? const NullValue() : const DecimalValue('2.3'),
        TextValue(mixedCurrency ? 'EUR' : currency),
      ],
      const <TypedValue>[
        TextValue('North'),
        TextValue('B'),
        NullValue(),
        TextValue('USD'),
      ],
      <TypedValue>[
        const TextValue('South'),
        const TextValue('A'),
        allNullAmounts ? const NullValue() : const DecimalValue('4'),
        TextValue(currency),
      ],
    ],
    partial: partial,
    continuation: continuation,
  );
}

final numericFormat = FormatSpec(
  schemaVersion: 1,
  fields: <String, Object?>{'kind': 'number'},
);

Set<ColumnId> get numericBindings => const <ColumnId>{
  'region',
  'period',
  'amount',
};

void main() {
  group('matrix projection', () {
    test('emits only complete matrix visual data', () {
      final projection = MatrixProjection.fromBatch(
        batch: batch(),
        rowColumnId: 'region',
        columnColumnId: 'period',
        valueColumnId: 'amount',
        authorizedBindingColumnIds: numericBindings,
        aggregation: MatrixAggregation.sum,
        valueFormat: numericFormat,
      );
      final visual = projection.toVisualData();
      expect(visual.fields['visualSchema'], 1);
      expect(visual.fields['kind'], 'matrix');
      expect(visual.fields['state'], 'ready');
      expect(visual.fields['complete'], isTrue);
      expect(visual.fields['grandTotal'], const DecimalValue('7.5'));

      expect(
        () => MatrixProjection.fromBatch(
          batch: batch(partial: true),
          rowColumnId: 'region',
          columnColumnId: 'period',
          valueColumnId: 'amount',
          authorizedBindingColumnIds: numericBindings,
          aggregation: MatrixAggregation.sum,
          valueFormat: numericFormat,
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
    });

    test('groups exact decimals and emits row, column, and grand totals', () {
      final result = MatrixProjection.fromBatch(
        batch: batch(),
        rowColumnId: 'region',
        columnColumnId: 'period',
        valueColumnId: 'amount',
        authorizedBindingColumnIds: numericBindings,
        aggregation: MatrixAggregation.sum,
        valueFormat: numericFormat,
      );

      expect(result.rowHeaders, <TypedValue>[
        const TextValue('North'),
        const TextValue('South'),
      ]);
      expect(result.columnHeaders, <TypedValue>[
        const TextValue('A'),
        const TextValue('B'),
      ]);
      expect(result.cellAt(0, 0), const DecimalValue('3.5'));
      expect(result.cellAt(0, 1), isA<NullValue>());
      expect(result.rowTotals[0], const DecimalValue('3.5'));
      expect(result.rowTotals[1], const DecimalValue('4'));
      expect(result.columnTotals[0], const DecimalValue('7.5'));
      expect(result.columnTotals[1], isA<NullValue>());
      expect(result.grandTotal, const DecimalValue('7.5'));
    });

    test('count excludes null and preserves an explicit zero total', () {
      final result = MatrixProjection.fromBatch(
        batch: batch(),
        rowColumnId: 'region',
        columnColumnId: 'period',
        valueColumnId: 'amount',
        authorizedBindingColumnIds: numericBindings,
        aggregation: MatrixAggregation.count,
        valueFormat: numericFormat,
      );

      expect(result.cellAt(0, 0), const IntegerValue(2));
      expect(result.cellAt(0, 1), const IntegerValue(0));
      expect(result.columnTotals[1], const IntegerValue(0));
      expect(result.grandTotal, const IntegerValue(3));
    });

    test('requires complete results, explicit aggregation, and authorized bindings', () {
      expect(
        () => MatrixProjection.fromBatch(
          batch: batch(partial: true),
          rowColumnId: 'region',
          columnColumnId: 'period',
          valueColumnId: 'amount',
          authorizedBindingColumnIds: numericBindings,
          aggregation: MatrixAggregation.sum,
          valueFormat: numericFormat,
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
      expect(
        () => MatrixProjection.fromBatch(
          batch: batch(),
          rowColumnId: 'region',
          columnColumnId: 'period',
          valueColumnId: 'amount',
          authorizedBindingColumnIds: numericBindings,
          aggregation: null,
          valueFormat: numericFormat,
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
      expect(
        () => MatrixProjection.fromBatch(
          batch: batch(),
          rowColumnId: 'region',
          columnColumnId: 'period',
          valueColumnId: 'amount',
          authorizedBindingColumnIds: const <ColumnId>{'region', 'amount'},
          aggregation: MatrixAggregation.sum,
          valueFormat: numericFormat,
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
    });

    test(
      'rejects mixed currency totals and requires a bound currency code',
      () {
        final currencyFormat = FormatSpec(
          schemaVersion: 1,
          fields: <String, Object?>{
            'kind': 'currency',
            'currency': <String, Object?>{'code': 'USD'},
          },
        );

        expect(
          () => MatrixProjection.fromBatch(
            batch: batch(currency: 'USD', mixedCurrency: true),
            rowColumnId: 'region',
            columnColumnId: 'period',
            valueColumnId: 'amount',
            authorizedBindingColumnIds: const <ColumnId>{
              'region',
              'period',
              'amount',
              'currency',
            },
            aggregation: MatrixAggregation.sum,
            valueFormat: currencyFormat,
            currencyCodeColumnId: 'currency',
          ),
          throwsA(isA<MatrixProjectionException>()),
        );
        expect(
          () => MatrixProjection.fromBatch(
            batch: batch(),
            rowColumnId: 'region',
            columnColumnId: 'period',
            valueColumnId: 'amount',
            authorizedBindingColumnIds: numericBindings,
            aggregation: MatrixAggregation.sum,
            valueFormat: currencyFormat,
          ),
          throwsA(isA<MatrixProjectionException>()),
        );
        expect(
          () => MatrixProjection.fromBatch(
            batch: batch(),
            rowColumnId: 'region',
            columnColumnId: 'period',
            valueColumnId: 'amount',
            authorizedBindingColumnIds: numericBindings,
            aggregation: MatrixAggregation.sum,
            valueFormat: currencyFormat,
            currencyCodeColumnId: 'currency',
          ),
          throwsA(isA<MatrixProjectionException>()),
        );
      },
    );

    test('all-null currency amounts produce null totals', () {
      final currencyFormat = FormatSpec(
        schemaVersion: 1,
        fields: <String, Object?>{
          'kind': 'currency',
          'currency': <String, Object?>{'code': 'USD'},
        },
      );
      final result = MatrixProjection.fromBatch(
        batch: batch(allNullAmounts: true),
        rowColumnId: 'region',
        columnColumnId: 'period',
        valueColumnId: 'amount',
        authorizedBindingColumnIds: const <ColumnId>{
          'region',
          'period',
          'amount',
          'currency',
        },
        aggregation: MatrixAggregation.sum,
        valueFormat: currencyFormat,
        currencyCodeColumnId: 'currency',
      );

      expect(result.grandTotal, isA<NullValue>());
      expect(result.rowTotals.values, everyElement(isA<NullValue>()));
    });

    test('currency totals read only an explicitly authorized code binding', () {
      final currencyFormat = FormatSpec(
        schemaVersion: 1,
        fields: <String, Object?>{
          'kind': 'currency',
          'currency': <String, Object?>{'code': 'USD'},
        },
      );
      final result = MatrixProjection.fromBatch(
        batch: batch(),
        rowColumnId: 'region',
        columnColumnId: 'period',
        valueColumnId: 'amount',
        authorizedBindingColumnIds: const <ColumnId>{
          'region',
          'period',
          'amount',
          'currency',
        },
        aggregation: MatrixAggregation.sum,
        valueFormat: currencyFormat,
        currencyCodeColumnId: 'currency',
      );

      expect(result.grandTotal, const DecimalValue('7.5'));
    });

    test('rejects currency bindings supplied for non-currency sums', () {
      expect(
        () => MatrixProjection.fromBatch(
          batch: batch(),
          rowColumnId: 'region',
          columnColumnId: 'period',
          valueColumnId: 'amount',
          authorizedBindingColumnIds: numericBindings,
          aggregation: MatrixAggregation.sum,
          valueFormat: numericFormat,
          currencyCodeColumnId: 'currency',
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
    });

    test('does not format a count aggregation as currency', () {
      final currencyFormat = FormatSpec(
        schemaVersion: 1,
        fields: <String, Object?>{
          'kind': 'currency',
          'currency': <String, Object?>{'code': 'USD'},
        },
      );

      expect(
        () => MatrixProjection.fromBatch(
          batch: batch(),
          rowColumnId: 'region',
          columnColumnId: 'period',
          valueColumnId: 'amount',
          authorizedBindingColumnIds: numericBindings,
          aggregation: MatrixAggregation.count,
          valueFormat: currencyFormat,
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
    });

    test('rejects continuation pages before claiming exact matrix totals', () {
      expect(
        () => MatrixProjection.fromBatch(
          batch: batch(continuation: 'next-page'),
          rowColumnId: 'region',
          columnColumnId: 'period',
          valueColumnId: 'amount',
          authorizedBindingColumnIds: numericBindings,
          aggregation: MatrixAggregation.sum,
          valueFormat: numericFormat,
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
    });

    test('bounds decimal inputs and aggregate totals', () {
      final columns = const <QueryColumn>[
        QueryColumn(id: 'row', name: 'Row', logicalType: 'text'),
        QueryColumn(id: 'column', name: 'Column', logicalType: 'text'),
        QueryColumn(id: 'value', name: 'Value', logicalType: 'decimal'),
      ];
      final inputBindings = const <ColumnId>{'row', 'column', 'value'};
      QueryBatch inputBatch(List<List<TypedValue>> rows) => QueryBatch(
        columns: columns,
        rows: rows,
        partial: false,
      );
      MatrixProjection project(QueryBatch queryBatch) =>
          MatrixProjection.fromBatch(
            batch: queryBatch,
            rowColumnId: 'row',
            columnColumnId: 'column',
            valueColumnId: 'value',
            authorizedBindingColumnIds: inputBindings,
            aggregation: MatrixAggregation.sum,
            valueFormat: numericFormat,
          );

      expect(
        () => project(
          inputBatch(<List<TypedValue>>[
            <TypedValue>[
              const TextValue('A'),
              const TextValue('A'),
              DecimalValue(List<String>.filled(513, '9').join()),
            ],
          ]),
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
      expect(
        () => project(
          inputBatch(
            List<List<TypedValue>>.generate(
              1000,
              (_) => <TypedValue>[
                const TextValue('A'),
                const TextValue('A'),
                DecimalValue(List<String>.filled(512, '9').join()),
              ],
            ),
          ),
        ),
        throwsA(isA<MatrixProjectionException>()),
      );
    });
  });
}
