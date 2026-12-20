import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

import '../registry/authorized_visual_view.dart';
import '../registry/registered_authorized_visual_view.dart';
import 'visual_matrix_data.dart';
import 'visual_state_panel.dart';

typedef MatrixCellFormatter = String Function(
  Object value,
  FormatSpec format,
  LocaleTag locale,
);

/// Renders only a visual DTO that has passed the live authorization gate.
final class VisualMatrixTable extends StatelessWidget {
  const VisualMatrixTable({
    required this.data,
    required this.resultsPort,
    required this.context,
    required this.rowFormat,
    required this.columnFormat,
    required this.valueFormat,
    required this.locale,
    required this.formatValue,
    super.key,
  });

  final AuthorizedVisualData data;
  final AuthorizedQueryResultsPort resultsPort;
  final OperationContext context;
  final FormatSpec rowFormat;
  final FormatSpec columnFormat;
  final FormatSpec valueFormat;
  final LocaleTag locale;
  final MatrixCellFormatter formatValue;

  @override
  Widget build(BuildContext context) => AuthorizedVisualView(
    data: data,
    resultsPort: resultsPort,
    context: this.context,
    builder: (_, visualData) => _MatrixPayload(
      data: visualData,
      rowFormat: rowFormat,
      columnFormat: columnFormat,
      valueFormat: valueFormat,
      locale: locale,
      formatValue: formatValue,
    ),
  );
}

final class RegisteredVisualMatrix extends StatelessWidget {
  const RegisteredVisualMatrix({
    required this.results,
    required this.visuals,
    required this.operation,
    required this.reference,
    required this.valueFormat,
    required this.locale,
    required this.formatValue,
    super.key,
  });

  final ErrorAwareQueryResultsPort results;
  final RegisteredVisualizationPort visuals;
  final OperationContext operation;
  final RegisteredVisualRef reference;
  final FormatSpec valueFormat;
  final LocaleTag locale;
  final MatrixCellFormatter formatValue;

  @override
  Widget build(BuildContext context) => RegisteredAuthorizedVisualView(
    resultsPort: results,
    visualPort: visuals,
    context: operation,
    visual: reference,
    builder: (_, lease, _) => _MatrixPayload(
      data: lease.data,
      rowFormat: FormatSpec(schemaVersion: 1, fields: const {}),
      columnFormat: FormatSpec(schemaVersion: 1, fields: const {}),
      valueFormat: valueFormat,
      locale: locale,
      formatValue: formatValue,
    ),
  );
}

final class _MatrixPayload extends StatelessWidget {
  const _MatrixPayload({
    required this.data,
    required this.rowFormat,
    required this.columnFormat,
    required this.valueFormat,
    required this.locale,
    required this.formatValue,
  });
  final VisualData data;
  final FormatSpec rowFormat;
  final FormatSpec columnFormat;
  final FormatSpec valueFormat;
  final LocaleTag locale;
  final MatrixCellFormatter formatValue;

  @override
  Widget build(BuildContext context) {
    final visualData = data;
    if (visualData.fields['state'] == 'partial' ||
        visualData.fields['complete'] == false) {
      final rawIssues = visualData.fields['issues'];
      final issueCount = rawIssues is List && rawIssues.length <= 4096
          ? rawIssues.length
          : 0;
      return VisualStatePanel(
        state: VisualLoadState.partial,
        message: issueCount > 0
            ? '$issueCount matrix values could not be computed; totals are unavailable.'
            : 'Matrix totals are unavailable for partial data.',
        child: SizedBox.shrink(),
      );
    }

    try {
      final matrix = MatrixViewData.fromVisualData(visualData);
      if (visualData.fields['state'] == 'empty' ||
          matrix.rowHeaders.isEmpty ||
          matrix.columnHeaders.isEmpty) {
        return const VisualStatePanel(
          state: VisualLoadState.empty,
          message: 'No matrix groups',
          child: SizedBox.shrink(),
        );
      }
      return _table(matrix);
    } on Exception {
      return const VisualStatePanel(
        state: VisualLoadState.error,
        message: 'Matrix data or format is invalid.',
        child: SizedBox.shrink(),
      );
    }
  }

  Widget _table(MatrixViewData data) {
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
