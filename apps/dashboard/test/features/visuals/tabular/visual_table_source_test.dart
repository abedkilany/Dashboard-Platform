import 'package:dashboard_app/features/visuals/tabular/visual_cell_style.dart';
import 'package:dashboard_app/features/visuals/tabular/visual_table_data.dart';
import 'package:dashboard_app/features/visuals/tabular/visual_table_source.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test/test.dart';

void main() {
  group('visual table data source', () {
    test('selection callback reports the original row after sorting', () {
      final selectedRows = <(int, bool)>[];
      final source = VisualTableDataSource.fromBatch(
        QueryBatch(
          partial: false,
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
          partial: false,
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

    test('partial rows are approximate and keep matched literal styling', () {
      final source = VisualTableDataSource.fromBatch(
        QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'amount', name: 'Amount', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(5)],
          ],
          partial: true,
        ),
        const <ColumnId>{'amount'},
        const <ColumnId, FormatSpec>{},
        const LocaleTag('en-US'),
        (_, _, _) => '5',
        (_, value) => value is IntegerValue
            ? const VisualCellStyle(fillColor: '#00FF00')
            : null,
        null,
      );

      expect(source.isRowCountApproximate, isTrue);
      final cell = source.getRow(0)!.cells.single.child as Container;
      expect(
        (cell.decoration! as BoxDecoration).color,
        const Color(0xff00ff00),
      );
      source.dispose();
    });

    test('malformed rows remain an explicit table source failure', () {
      final source = VisualTableDataSource.fromBatch(
        QueryBatch(
          partial: false,
          columns: const <QueryColumn>[
            QueryColumn(id: 'amount', name: 'Amount', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(5), IntegerValue(6)],
          ],
        ),
        const <ColumnId>{'amount'},
        const <ColumnId, FormatSpec>{},
        const LocaleTag('en-US'),
        (_, _, _) => 'value',
        (_, _) => null,
        null,
      );

      expect(source.failure, isNotNull);
      expect(source.rowCount, 0);
      source.dispose();
    });
  });
}
