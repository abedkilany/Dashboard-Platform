import 'package:dashboard_contracts/dashboard_contracts.dart';

enum ProfileParameterType { text, integer, decimal, boolean, uri }

final class ConnectionParameterSpec {
  const ConnectionParameterSpec({
    required this.name,
    required this.type,
    this.required = false,
    this.nullable = false,
    this.minimum,
    this.maximum,
  });
  final String name;
  final ProfileParameterType type;
  final bool required;
  final bool nullable;
  final num? minimum;
  final num? maximum;
}

final class ProfileValidationIssue {
  const ProfileValidationIssue(this.field, this.message);
  final String field;
  final String message;
}

/// Pure validation for F004/F015; never performs network access or stores secrets.
List<ProfileValidationIssue> validateConnectionProfile(
  ConnectionProfileDraft draft, {
  Iterable<String> existingNames = const <String>[],
  Iterable<ConnectionParameterSpec> parameterSpecs =
      const <ConnectionParameterSpec>[],
}) {
  final issues = <ProfileValidationIssue>[];
  if (draft.id.trim().isEmpty)
    issues.add(const ProfileValidationIssue('id', 'Profile ID is required.'));
  if (draft.name.trim().isEmpty)
    issues.add(
      const ProfileValidationIssue('name', 'Profile name is required.'),
    );
  if (existingNames.any(
    (name) => name.trim().toLowerCase() == draft.name.trim().toLowerCase(),
  )) {
    issues.add(
      const ProfileValidationIssue(
        'name',
        'A profile with this scoped name already exists.',
      ),
    );
  }
  if (draft.providerId.trim().isEmpty)
    issues.add(
      const ProfileValidationIssue(
        'providerId',
        'Select a supported provider.',
      ),
    );
  final endpoint = draft.endpoint;
  if (!endpoint.hasAuthority || endpoint.host.trim().isEmpty) {
    issues.add(const ProfileValidationIssue('endpoint', 'Enter a valid host.'));
  } else if (endpoint.port < 1 || endpoint.port > 65535) {
    issues.add(
      const ProfileValidationIssue(
        'endpoint.port',
        'Port must be between 1 and 65535.',
      ),
    );
  }
  final specs = {for (final spec in parameterSpecs) spec.name: spec};
  for (final spec in specs.values) {
    final value = draft.parameters[spec.name];
    if (value == null) {
      if (spec.required)
        issues.add(
          ProfileValidationIssue(
            spec.name,
            'This connection parameter is required.',
          ),
        );
      if (draft.parameters.containsKey(spec.name) && !spec.nullable) {
        issues.add(
          ProfileValidationIssue(
            spec.name,
            'This connection parameter cannot be null.',
          ),
        );
      }
      continue;
    }
    if (!_matches(spec.type, value)) {
      issues.add(
        ProfileValidationIssue(spec.name, 'Expected ${spec.type.name} value.'),
      );
      continue;
    }
    final numeric = switch (value) {
      IntegerParameterValue(:final value) => value,
      DecimalParameterValue(:final value) => value,
      _ => null,
    };
    if (numeric != null &&
        ((spec.minimum != null && numeric < spec.minimum!) ||
            (spec.maximum != null && numeric > spec.maximum!))) {
      issues.add(
        ProfileValidationIssue(
          spec.name,
          'Value is outside the supported range.',
        ),
      );
    }
  }
  for (final name in draft.parameters.keys) {
    if (!specs.containsKey(name))
      issues.add(
        ProfileValidationIssue(
          name,
          'Parameter is not supported by this provider.',
        ),
      );
  }
  return List<ProfileValidationIssue>.unmodifiable(issues);
}

bool _matches(ProfileParameterType type, ConnectionParameterValue value) =>
    switch ((type, value)) {
      (ProfileParameterType.text, TextParameterValue()) => true,
      (ProfileParameterType.integer, IntegerParameterValue()) => true,
      (ProfileParameterType.decimal, DecimalParameterValue()) => true,
      (ProfileParameterType.boolean, BooleanParameterValue()) => true,
      (ProfileParameterType.uri, UriParameterValue()) => true,
      _ => false,
    };
