import 'package:dashboard_contracts/dashboard_contracts.dart';

VisualSpec visual({
  required String type,
  required List<VisualBinding> bindings,
  Map<String, Object?> style = const <String, Object?>{},
  int revision = 1,
}) => VisualSpec(
  id: 'visual-1',
  type: type,
  bindings: bindings,
  format: FormatSpec(schemaVersion: 1, fields: const <String, Object?>{}),
  style: VisualStyle(schemaVersion: 1, fields: style),
  interaction: VisualInteraction(
    schemaVersion: 1,
    fields: const <String, Object?>{},
  ),
  revision: revision,
);

QueryBatch batch(
  List<QueryColumn> columns,
  List<List<TypedValue>> rows, {
  bool partial = false,
  String? continuation,
}) => QueryBatch(
  columns: columns,
  rows: rows,
  partial: partial,
  continuation: continuation,
);

QueryColumn column(String id, String logicalType) =>
    QueryColumn(id: id, name: id, logicalType: logicalType);
