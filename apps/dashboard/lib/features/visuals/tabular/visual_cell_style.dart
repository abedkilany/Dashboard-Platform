import 'package:dashboard_contracts/dashboard_contracts.dart';

typedef VisualCellStyleResolver = VisualCellStyle? Function(
  ColumnId columnId,
  TypedValue value,
);

final class VisualCellStyle {
  const VisualCellStyle({this.textColor, this.fillColor});

  final String? textColor;
  final String? fillColor;
}
