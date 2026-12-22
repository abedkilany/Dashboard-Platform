final class DeclarativeVisualIssue {
  const DeclarativeVisualIssue(this.path, this.message);
  final String path;
  final String message;
}

final class DeclarativeVisualValidation {
  DeclarativeVisualValidation(List<DeclarativeVisualIssue> issues)
    : issues = List<DeclarativeVisualIssue>.unmodifiable(issues);
  final List<DeclarativeVisualIssue> issues;
  bool get isValid => issues.isEmpty;
}
