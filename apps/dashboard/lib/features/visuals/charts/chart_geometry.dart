/// Stable normalized coordinate for finite values and ranges.
///
/// Scaling before subtraction prevents an otherwise valid interval such as
/// -1e308..1e308 from overflowing to infinity in chart geometry.
double chartUnitFraction(
  double value, {
  required double minimum,
  required double maximum,
}) {
  if (minimum == maximum) return 0.5;
  final scale = minimum.abs() > maximum.abs()
      ? minimum.abs()
      : maximum.abs();
  if (scale == 0) return 0.5;
  final scaledMinimum = minimum / scale;
  final scaledMaximum = maximum / scale;
  final scaledValue = value / scale;
  return (scaledValue - scaledMinimum) / (scaledMaximum - scaledMinimum);
}

/// Interpolates finite chart bounds without subtracting opposite extremes.
double interpolateChartNumber(
  double minimum,
  double maximum,
  double fraction,
) =>
    minimum * (1 - fraction) + maximum * fraction;
