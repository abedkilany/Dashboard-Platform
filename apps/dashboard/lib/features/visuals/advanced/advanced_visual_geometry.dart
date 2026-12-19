import '../charts/chart_geometry.dart';

/// Normalizes a finite advanced-visual coordinate without overflowing when
/// the data range spans opposite large values.
double advancedVisualUnitFraction(
  double value, {
  required double minimum,
  required double maximum,
}) {
  if (!value.isFinite || !minimum.isFinite || !maximum.isFinite) return .5;
  if (minimum == maximum) return .5;
  final fraction = chartUnitFraction(
    value,
    minimum: minimum,
    maximum: maximum,
  );
  if (!fraction.isFinite) return .5;
  return fraction.clamp(0.0, 1.0).toDouble();
}
