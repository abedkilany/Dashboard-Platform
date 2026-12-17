import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

import 'visual_matrix_data.dart';
import 'visual_state_panel.dart';

typedef MatrixCellFormatter = String Function(
  Object value,
  FormatSpec format,
  LocaleTag locale,
);

/// Renders a pre-aggregated bounded matrix; it does not query or recompute data.
final class VisualMatrixTable extends StatelessWidget {
  const VisualMatrixTable({
    required this.data,
    required this.rowFormat,
    required this.columnFormat,
    required this.valueFormat,
    required this.locale,
    required this.formatValue,
    super.key,
  });

  final MatrixViewData data;
  final FormatSpec rowFormat;
  final FormatSpec columnFormat;
  final FormatSpec valueFormat;
  final LocaleTag locale;
  final MatrixCellFormatter formatValue;

  @override
  Widget build(BuildContext context) {
    if (!data.complete) {
      return const VisualStatePanel(
        state: VisualLoadState.error,
        message: 'Matrix totals are unavailable for a partial result',
        child: SizedBox.shrink(),
      );
    }
    if (data.rowHeaders.isEmpty || data.columnHeaders.isEmpty) {
      return const VisualStatePanel(
        state: VisualLoadState.empty,
        message: 'No matrix groups',
        child: SizedBox.shrink(),
      );
    }
    final totalsLabel = const TextValue('Total');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Semantics(
          label: 'Aggregation: ${data.aggregation}',
          child: Text('Aggregation: ${data.aggregation}'),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(
            child: DataTable(
              columns: <DataColumn>[
                const DataColumn(label: Text('')),
                for (final header in data.columnHeaders)
                  DataColumn(
                    label: Text(
                      formatValue(header, columnFormat, locale),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    numeric: true,
                  ),
                DataColumn(
                  label: Text(formatValue(totalsLabel, columnFormat, locale)),
                  numeric: true,
                ),
              ],
              rows: <DataRow>[
                for (var row = 0; row < data.rowHeaders.length; row++)
                  DataRow(
                    cells: <DataCell>[
                      DataCell(
                        Text(
                          formatValue(data.rowHeaders[row], rowFormat, locale),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final cell in data.cells[row])
                        DataCell(
                          Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              formatValue(cell, valueFormat, locale),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      DataCell(
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            formatValue(
                              data.rowTotals[row],
                              valueFormat,
                              locale,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                DataRow(
                  cells: <DataCell>[
                    DataCell(Text(formatValue(totalsLabel, rowFormat, locale))),
                    for (final total in data.columnTotals)
                      DataCell(
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(formatValue(total, valueFormat, locale)),
                        ),
                      ),
                    DataCell(
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          formatValue(data.grandTotal, valueFormat, locale),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
