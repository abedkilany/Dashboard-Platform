import 'package:dashboard_app/features/visuals/tabular/visual_cell_style.dart';
import 'package:dashboard_app/features/visuals/tabular/visual_table_data.dart';
import 'package:dashboard_app/features/visuals/tabular/visual_table_source.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';
import 'package:test/test.dart';

void main() {
  test('only an explicit masked issue renders an accessible error marker', () {
    final source = VisualTableDataSource.fromBatch(
      QueryBatch(
        partial: false,
        columns: const <QueryColumn>[
          QueryColumn(id: 'value', name: 'Value', logicalType: 'decimal'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[NullValue()],
        ],
      ),
      const <ColumnId>{'value'},
      const <ColumnId, FormatSpec>{},
      const LocaleTag('en-US'),
      (_, _, _) => '',
      (_, _) => null,
      null,
      cellIssues: const <TableCellIssue>[
        TableCellIssue(
          rowIndex: 0,
          columnId: 'value',
          code: 'conversion.invalid',
        ),
      ],
    );
    final cell = source.getRow(0)!.cells.single.child as Container;
    final tooltip = cell.child! as Tooltip;
    final semantics = tooltip.child! as Semantics;

    expect(tooltip.message, 'Value not computed: conversion.invalid');
    expect(
      semantics.properties.label,
      'Value not computed: conversion.invalid',
    );
    source.dispose();
  });

  test('ordinary null remains unmarked', () {
    final source = VisualTableDataSource.fromBatch(
      QueryBatch(
        partial: false,
        columns: const <QueryColumn>[
          QueryColumn(id: 'value', name: 'Value', logicalType: 'decimal'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[NullValue()],
        ],
      ),
      const <ColumnId>{'value'},
      const <ColumnId, FormatSpec>{},
      const LocaleTag('en-US'),
      (_, _, _) => '',
      (_, _) => null,
      null,
    );
    final cell = source.getRow(0)!.cells.single.child as Container;

    expect(cell.child, isA<Text>());
    source.dispose();
  });
}
