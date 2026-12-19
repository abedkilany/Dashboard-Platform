import 'package:dashboard_app/features/visuals/tabular/visual_cell_style.dart';
import 'package:dashboard_app/features/visuals/tabular/visual_table_data.dart';
import 'package:dashboard_app/features/visuals/tabular/visual_table_source.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';
import 'package:test/test.dart';

void main() {
  group('visual table data source', () {
    test('selection callback reports the original row after sorting', () {
      final selectedRows = <(int, bool)>[];
      final source = VisualTableDataSource.fromBatch(
        QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'amount', name: 'Amount', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(20)],
            <TypedValue>[IntegerValue(10)],
          ],
        ),
        const <ColumnId>{'amount'},
        const <ColumnId, FormatSpec>{},
        const LocaleTag('en-US'),
        (_, _, _) => 'value',
        (_, _) => null,
        (row, selected) => selectedRows.add((row, selected)),
      );

      source.sortBy(0, true);
      final row = source.getRow(0)!;
      row.onSelectChanged!(true);

      expect(selectedRows, <(int, bool)>[(1, true)]);
      expect(source.selectedRowCount, 1);
      source.dispose();
    });

    test('masked error cells do not receive null conditional formatting', () {
      final source = VisualTableDataSource.fromBatch(
        QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[NullValue()],
          ],
        ),
        const <ColumnId>{'amount'},
        const <ColumnId, FormatSpec>{},
        const LocaleTag('en-US'),
        (_, _, _) => 'value',
        (_, value) => value is NullValue
            ? const VisualCellStyle(fillColor: '#FF0000')
            : null,
        null,
        cellIssues: const <TableCellIssue>[
          TableCellIssue(
            rowIndex: 0,
            columnId: 'amount',
            code: 'operator.error',
          ),
        ],
      );

      final row = source.getRow(0)!;
      final cell = row.cells.single.child as Container;
      expect((cell.decoration! as BoxDecoration).color, isNull);

      source.dispose();
    });
  });
}
