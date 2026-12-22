part of 'declarative_visual_mark_validator.dart';

const _forbiddenKeys = <String>{
  'script',
  'javascript',
  'wasm',
  'url',
  'sourcecode',
  'plugin',
  'nativeplugin',
  'file',
  'path',
  'expression',
  'function',
};
const _colors = <String>{
  'theme:primary',
  'theme:secondary',
  'theme:surface',
  'theme:error',
  'theme:onSurface',
};

bool _normalized(Object? value) =>
    value is num && value.isFinite && value >= 0 && value <= 1;

bool _safeColor(Object? value) {
  if (value is! String) return false;
  return _colors.contains(value) ||
      RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value);
}

void _walk(
  Object? value,
  String path,
  List<DeclarativeVisualIssue> issues,
  int depth,
  int maxDepth,
) {
  if (depth > maxDepth) {
    issues.add(DeclarativeVisualIssue(path, 'Maximum nesting depth exceeded.'));
    return;
  }
  if (value is Map) {
    for (final entry in value.entries) {
      if (entry.key is! String) {
        issues.add(
          DeclarativeVisualIssue(path, 'Object keys must be strings.'),
        );
        continue;
      }
      final key = entry.key as String;
      if (_forbiddenKeys.contains(key.toLowerCase())) {
        issues.add(
          DeclarativeVisualIssue(
            path + '.' + key,
            'Executable/external field is forbidden.',
          ),
        );
      }
      _walk(entry.value, path + '.' + key, issues, depth + 1, maxDepth);
    }
  } else if (value is List) {
    for (var i = 0; i < value.length; i++) {
      _walk(
        value[i],
        path + '[' + i.toString() + ']',
        issues,
        depth + 1,
        maxDepth,
      );
    }
  } else if (value is String) {
    final lower = value.toLowerCase();
    if (lower.contains('javascript:') ||
        lower.contains('http://') ||
        lower.contains('https://') ||
        lower.contains('<script')) {
      issues.add(
        DeclarativeVisualIssue(path, 'External/executable text is forbidden.'),
      );
    }
  } else if (value != null && value is! num && value is! bool) {
    issues.add(DeclarativeVisualIssue(path, 'Unsupported data value.'));
  }
}

Map<String, Object?>? _asStringMap(
  Map<Object?, Object?> raw,
  String path,
  List<DeclarativeVisualIssue> issues,
) {
  final result = <String, Object?>{};
  for (final entry in raw.entries) {
    if (entry.key is! String) {
      issues.add(DeclarativeVisualIssue(path, 'Object keys must be strings.'));
      return null;
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}
