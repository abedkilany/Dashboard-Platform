import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

import '../registry/authorized_visual_view.dart';
import 'chart_visual.dart';

/// Live chart renderer that keeps raw [VisualData] behind the D03 render gate.
final class AuthorizedChartVisual extends StatelessWidget {
  const AuthorizedChartVisual({
    super.key,
    required this.spec,
    required this.resultsPort,
    required this.operationContext,
    this.data,
    this.isLoading = false,
    this.hasError = false,
  });

  final VisualSpec spec;
  final AuthorizedQueryResultsPort resultsPort;
  final OperationContext operationContext;
  final AuthorizedVisualData? data;
  final bool isLoading;
  final bool hasError;

  @override
  Widget build(BuildContext context) => AuthorizedVisualView(
    resultsPort: resultsPort,
    context: operationContext,
    data: data,
    isLoading: isLoading,
    hasError: hasError,
    builder: (context, visualData) => ChartVisual(
      spec: spec,
      data: visualData,
    ),
  );
}
