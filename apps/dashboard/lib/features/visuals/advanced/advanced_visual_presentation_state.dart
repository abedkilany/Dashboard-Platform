/// Validates the state and bounded warnings carried by an advanced visual DTO.
/// The UI uses this to avoid presenting an incomplete empty result as complete.
final class AdvancedVisualPresentationState {
  AdvancedVisualPresentationState._({
    required this.state,
    required this.pointCount,
    required List<String> warnings,
  }) : warnings = List<String>.unmodifiable(warnings);

  factory AdvancedVisualPresentationState.decode({
    required Object? rawState,
    required Object? rawWarnings,
    required int pointCount,
  }) {
    if (rawState is! String ||
        !const <String>{'ready', 'partial', 'empty'}.contains(rawState) ||
        pointCount < 0) {
      throw const FormatException('Unsupported advanced visual state.');
    }
    if (rawWarnings is! List<Object?> ||
        rawWarnings.length > 32 ||
        rawWarnings.any(
          (warning) =>
              warning is! String ||
              warning.isEmpty ||
              warning.length > 256,
        )) {
      throw const FormatException('Invalid advanced visual warnings.');
    }
    return AdvancedVisualPresentationState._(
      state: rawState,
      pointCount: pointCount,
      warnings: rawWarnings.cast<String>(),
    );
  }

  final String state;
  final int pointCount;
  final List<String> warnings;

  bool get isPartial => state == 'partial';

  String? get emptyMessage {
    if (state == 'partial' && pointCount == 0) {
      return 'Partial result. No complete visual points are available yet.';
    }
    if (state == 'empty' || pointCount == 0) {
      return 'No plottable data is available for this visual.';
    }
    return null;
  }

  String get warningSummary => warnings.join(' ');
}
