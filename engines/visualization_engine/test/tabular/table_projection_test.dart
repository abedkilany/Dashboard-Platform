import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/tabular/table_projection.dart';
import 'package:test/test.dart';

QueryBatch sample({bool partial = false, int extraRows = 0}) {
  final rows = <List<TypedValue>>[
    const <TypedValue>[TextValue('A'), DecimalValue('10.5')],
    const <TypedValue>[TextValue('B'), NullValue()],
    const <TypedValue>[TextValue('C'), DecimalValue('2.25')],
  ];
  for (var index = 0; index < extraRows; index++) {
    rows.add(<TypedValue>[
      TextValue('R$index'),
      DecimalValue(index.toString()),
    ]);
  }
  return QueryBatch(
    columns: const <QueryColumn>[
      QueryColumn(id: 'name', name: 'Name', logicalType: 'text'),
      QueryColumn(id: 'value', name: 'Value', logicalType: 'decimal'),
    ],
    rows: rows,
    partial: partial,
  );
}

void main() {
  group('table projection', () {
    test('projects only authorized columns and pages typed values', () {
      final projection = TableProjection.fromBatch(
        batch: sample(),
        authorizedBindingColumnIds: const <ColumnId>{'value'},
      );

      expect(projection.columns.map((column) => column.id), <String>['value']);
      expect(projection.page(0, 2), <List<TypedValue>>[
        const <TypedValue>[DecimalValue('10.5')],
        const <TypedValue>[NullValue()],
      ]);
      expect(projection.rowCount, 3);
      expect(projection.sortingAvailable, isTrue);
    });

    test(
      'sorts exact decimals stably and keeps nulls last in both directions',
      () {
        final projection = TableProjection.fromBatch(
          batch: sample(),
          authorizedBindingColumnIds: const <ColumnId>{'value'},
        ).sortRowsBy('value', ascending: false);

        expect(projection.page(0, 3), <List<TypedValue>>[
          const <TypedValue>[DecimalValue('10.5')],
          const <TypedValue>[DecimalValue('2.25')],
          const <TypedValue>[NullValue()],
        ]);
      },
    );

    test('rejects sorting a partial result and reports row caps', () {
      final partial = TableProjection.fromBatch(
        batch: sample(partial: true),
        authorizedBindingColumnIds: const <ColumnId>{'name'},
      );
      expect(partial.sortingAvailable, isFalse);
      expect(
        () => partial.sortRowsBy('name', ascending: true),
        throwsA(isA<TableProjectionException>()),
      );

      final capped = TableProjection.fromBatch(
        batch: sample(extraRows: 1001),
        authorizedBindingColumnIds: const <ColumnId>{'name'},
      );
      expect(capped.rowCount, 1000);
      expect(capped.wasCapped, isTrue);
      expect(capped.partial, isTrue);
    });

    test('emits only bound columns and keeps partial state explicit', () {
      final complete = TableProjection.fromBatch(
        batch: sample(),
        authorizedBindingColumnIds: const <ColumnId>{'value'},
      ).toVisualData();
      expect(complete.fields['visualSchema'], 1);
      expect(complete.fields['kind'], 'table');
      expect(complete.fields['state'], 'ready');
      expect(complete.fields['complete'], isTrue);
      expect(
        (complete.fields['columns'] as List<QueryColumn>).map(
          (column) => column.id,
        ),
        <String>['value'],
      );
      expect(
        (complete.fields['rows'] as List<List<TypedValue>>).single.length,
        1,
      );

      final partial = TableProjection.fromBatch(
        batch: sample(partial: true),
        authorizedBindingColumnIds: const <ColumnId>{'value'},
      ).toVisualData();
      expect(partial.fields['state'], 'partial');
      expect(partial.fields['complete'], isFalse);
      expect(partial.fields.containsKey('totals'), isFalse);
    });

    test(
      'rejects binding escalation, malformed row width, and unsafe limits',
      () {
        expect(
          () => TableProjection.fromBatch(
            batch: sample(),
            authorizedBindingColumnIds: const <ColumnId>{'secret'},
          ),
          throwsA(isA<TableProjectionException>()),
        );
        expect(
          () => TableProjection.fromBatch(
            batch: QueryBatch(
              columns: const <QueryColumn>[
                QueryColumn(id: 'x', name: 'X', logicalType: 'integer'),
              ],
              rows: const <List<TypedValue>>[
                <TypedValue>[IntegerValue(1), TextValue('extra')],
              ],
              partial: false,
            ),
            authorizedBindingColumnIds: const <ColumnId>{'x'},
          ),
          throwsA(isA<TableProjectionException>()),
        );
        expect(
          () => TableProjection.fromBatch(
            batch: sample(),
            authorizedBindingColumnIds: const <ColumnId>{'name'},
            maximumRows: 1001,
          ),
          throwsA(isA<TableProjectionException>()),
        );
      },
    );
  });
}
