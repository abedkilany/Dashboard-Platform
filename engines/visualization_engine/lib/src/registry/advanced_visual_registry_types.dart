/// Issue and registry descriptor types used by the versioned D08 registry.
enum AdvancedVisualIssueCode {
  unknownVisualType,
  unsupportedSchemaVersion,
  invalidBudget,
  duplicateBinding,
  missingBinding,
  invalidBindingType,
  malformedBatch,
  rowBudgetExceeded,
  unsafeCustomVisual,
  offlineGeometryUnavailable,
}

final class AdvancedVisualIssue {
  const AdvancedVisualIssue(this.code, this.message);
  final AdvancedVisualIssueCode code;
  final String message;
}

final class AdvancedVisualValidation {
  AdvancedVisualValidation(List<AdvancedVisualIssue> issues)
    : issues = List<AdvancedVisualIssue>.unmodifiable(issues);
  final List<AdvancedVisualIssue> issues;
  bool get isValid => issues.isEmpty;
}

final class VisualBindingRole {
  const VisualBindingRole(this.name, this.logicalTypes, {this.required = true});
  final String name;
  final Set<String> logicalTypes;
  final bool required;
}

final class AdvancedVisualDefinition {
  AdvancedVisualDefinition({
    required this.id,
    required this.version,
    required List<VisualBindingRole> roles,
  }) : roles = List<VisualBindingRole>.unmodifiable(roles);
  final String id;
  final int version;
  final List<VisualBindingRole> roles;
}
