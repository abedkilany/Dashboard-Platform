sealed class AdvancedProjectionResult {
  const AdvancedProjectionResult();
}

final class AdvancedProjectionFailure extends AdvancedProjectionResult {
  const AdvancedProjectionFailure(this.code, this.message);
  final String code;
  final String message;
}

final class AdvancedProjectionSuccess extends AdvancedProjectionResult {
  AdvancedProjectionSuccess(List<Map<String, Object?>> points)
    : points = List<Map<String, Object?>>.unmodifiable(points);
  final List<Map<String, Object?>> points;
}

String frameTypedPathPart(String role, String value) =>
    role + value.length.toString() + ':' + value;
