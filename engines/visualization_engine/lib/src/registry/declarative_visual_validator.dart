import 'declarative_visual_mark_validator.dart';
import 'declarative_visual_types.dart';

abstract final class DeclarativeVisualValidator {
  static const builtInProfiles = <String>{'basic_marks_v1'};
  static const _topKeys = <String>{
    'schemaVersion',
    'profile',
    'marks',
    'encodings',
    'accessibilityLabel',
  };
  static const _channels = <String>{'x', 'y', 'color', 'size', 'text'};

  static DeclarativeVisualValidation validate(
    Object? raw, {
    required Set<String> boundRoles,
    int maxMarks = 128,
    int maxPathPoints = 512,
    int maxDepth = 8,
  }) {
    final issues = <DeclarativeVisualIssue>[];
    if (raw is! Map) {
      return DeclarativeVisualValidation(<DeclarativeVisualIssue>[
        const DeclarativeVisualIssue(r'$', 'Expected declarative object.'),
      ]);
    }
    final spec = _stringMap(raw, r'$', issues);
    if (spec == null) return DeclarativeVisualValidation(issues);
    _checkKeys(spec, _topKeys, r'$', issues);
    if (spec['schemaVersion'] != 1) {
      issues.add(
        const DeclarativeVisualIssue(
          r'$.schemaVersion',
          'Unknown custom-visual schema version.',
        ),
      );
    }
    if (spec['profile'] is! String ||
        !builtInProfiles.contains(spec['profile'])) {
      issues.add(
        const DeclarativeVisualIssue(
          r'$.profile',
          'Unknown or unapproved built-in profile.',
        ),
      );
    }
    final label = spec['accessibilityLabel'];
    if (label is! String || label.trim().isEmpty || label.length > 160) {
      issues.add(
        const DeclarativeVisualIssue(
          r'$.accessibilityLabel',
          'Accessible label must be 1..160 characters.',
        ),
      );
    }
    final marks = spec['marks'];
    if (marks is! List || marks.isEmpty || marks.length > maxMarks) {
      issues.add(
        DeclarativeVisualIssue(
          r'$.marks',
          'Expected 1..' + maxMarks.toString() + ' marks.',
        ),
      );
    } else {
      for (var i = 0; i < marks.length; i++) {
        issues.addAll(
          DeclarativeVisualMarkValidator.validate(
            marks[i],
            markPath: r'$.marks[' + i.toString() + ']',
            boundRoles: boundRoles,
            maxPathPoints: maxPathPoints,
            maxDepth: maxDepth,
          ),
        );
      }
    }
    final encodings = spec['encodings'];
    if (encodings is! Map) {
      issues.add(
        const DeclarativeVisualIssue(
          r'$.encodings',
          'Encodings must map built-in channels to bound roles.',
        ),
      );
    } else {
      for (final entry in encodings.entries) {
        if (entry.key is! String ||
            !_channels.contains(entry.key) ||
            entry.value is! String ||
            !boundRoles.contains(entry.value)) {
          issues.add(
            const DeclarativeVisualIssue(
              r'$.encodings',
              'Unknown channel or unbound role.',
            ),
          );
        }
      }
    }
    return DeclarativeVisualValidation(issues);
  }

  static Map<String, Object?>? _stringMap(
    Map<Object?, Object?> raw,
    String path,
    List<DeclarativeVisualIssue> issues,
  ) {
    final result = <String, Object?>{};
    for (final entry in raw.entries) {
      if (entry.key is! String) {
        issues.add(
          DeclarativeVisualIssue(path, 'Object keys must be strings.'),
        );
        return null;
      }
      result[entry.key as String] = entry.value;
    }
    return result;
  }

  static void _checkKeys(
    Map<String, Object?> object,
    Set<String> allowed,
    String path,
    List<DeclarativeVisualIssue> issues,
  ) {
    for (final key in object.keys) {
      if (!allowed.contains(key)) {
        issues.add(
          DeclarativeVisualIssue(path + '.' + key, 'Unknown property.'),
        );
      }
    }
  }
}
