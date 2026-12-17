import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Immutable matrix view data after an authorized, bounded query is grouped.
final class MatrixViewData {
  MatrixViewData({
    required List<TypedValue> rowHeaders,
    required List<TypedValue> columnHeaders,
    required List<List<TypedValue>> cells,
    required List<TypedValue> rowTotals,
    required List<TypedValue> columnTotals,
    required this.grandTotal,
    required this.aggregation,
    required this.complete,
  }) : rowHeaders = List<TypedValue>.unmodifiable(rowHeaders),
       columnHeaders = List<TypedValue>.unmodifiable(columnHeaders),
       cells = List<List<TypedValue>>.unmodifiable(
         cells.map(List<TypedValue>.unmodifiable),
       ),
       rowTotals = List<TypedValue>.unmodifiable(rowTotals),
       columnTotals = List<TypedValue>.unmodifiable(columnTotals) {
    if (rowHeaders.length > 30 || columnHeaders.length > 30) {
      throw ArgumentError('Matrix axes are capped at 30 groups.');
    }
    if (cells.length != rowHeaders.length ||
        cells.any((row) => row.length != columnHeaders.length) ||
        rowTotals.length != rowHeaders.length ||
        columnTotals.length != columnHeaders.length ||
        aggregation.isEmpty) {
      throw ArgumentError(
        'Matrix totals and cells must match the declared axes.',
      );
    }
  }

  final List<TypedValue> rowHeaders;
  final List<TypedValue> columnHeaders;
  final List<List<TypedValue>> cells;
  final List<TypedValue> rowTotals;
  final List<TypedValue> columnTotals;
  final TypedValue grandTotal;
  final String aggregation;
  final bool complete;
}
