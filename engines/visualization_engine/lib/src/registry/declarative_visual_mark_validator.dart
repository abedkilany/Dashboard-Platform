import 'declarative_visual_types.dart';

part 'declarative_visual_mark_safety.dart';

abstract final class DeclarativeVisualMarkValidator {
  static const allowedMarks = <String>{
    'rect',
    'line',
    'circle',
    'text',
    'path',
  };
  static const markKeys = <String>{
    'shape',
    'x',
    'y',
    'x2',
    'y2',
    'width',
    'height',
    'radius',
    'points',
    'text',
    'fill',
    'stroke',
    'strokeWidth',
    'columnRole',
  };

  static List<DeclarativeVisualIssue> validate(
    Object? raw, {
    required String markPath,
    required Set<String> boundRoles,
    required int maxPathPoints,
    required int maxDepth,
  }) {
    final issues = <DeclarativeVisualIssue>[];
    if (raw is! Map) {
      return <DeclarativeVisualIssue>[
        DeclarativeVisualIssue(markPath, 'Mark must be an object.'),
      ];
    }
    final mark = _asStringMap(raw, markPath, issues);
    if (mark == null) return issues;
    for (final key in mark.keys) {
      if (!markKeys.contains(key)) {
        issues.add(
          DeclarativeVisualIssue(markPath + '.' + key, 'Unknown property.'),
        );
      }
    }
    final shape = mark['shape'];
    if (shape is! String || !allowedMarks.contains(shape)) {
      issues.add(DeclarativeVisualIssue(markPath + '.shape', 'Unknown mark.'));
    } else {
      _checkRequiredGeometry(shape, mark, markPath, issues);
    }
    final role = mark['columnRole'];
    if (role != null && (role is! String || !boundRoles.contains(role))) {
      issues.add(
        DeclarativeVisualIssue(markPath + '.columnRole', 'Unbound role.'),
      );
    }
    for (final key in const <String>{
      'x',
      'y',
      'x2',
      'y2',
      'width',
      'height',
      'radius',
    }) {
      final value = mark[key];
      if (value != null && !_normalized(value)) {
        issues.add(
          DeclarativeVisualIssue(
            markPath + '.' + key,
            'Expected finite normalized geometry.',
          ),
        );
      }
    }
    final width = mark['width'], height = mark['height'];
    final x = mark['x'], y = mark['y'];
    if ((width is num && x is num && x + width > 1) ||
        (height is num && y is num && y + height > 1)) {
      issues.add(
        DeclarativeVisualIssue(
          markPath,
          'Shape exceeds normalized canvas bounds.',
        ),
      );
    }
    final radius = mark['radius'];
    if (radius is num &&
        x is num &&
        y is num &&
        (radius <= 0 || x + radius > 1 || y + radius > 1)) {
      issues.add(
        DeclarativeVisualIssue(
          markPath + '.radius',
          'Circle exceeds normalized canvas bounds.',
        ),
      );
    }
    final strokeWidth = mark['strokeWidth'];
    if (strokeWidth != null &&
        (strokeWidth is! num ||
            !strokeWidth.isFinite ||
            strokeWidth <= 0 ||
            strokeWidth > 32)) {
      issues.add(
        DeclarativeVisualIssue(
          markPath + '.strokeWidth',
          'Stroke width must be in (0,32].',
        ),
      );
    }
    for (final key in const <String>{'fill', 'stroke'}) {
      final color = mark[key];
      if (color != null && !_safeColor(color)) {
        issues.add(
          DeclarativeVisualIssue(
            markPath + '.' + key,
            'Color must be an approved token or #RRGGBB.',
          ),
        );
      }
    }
    final points = mark['points'];
    if (shape == 'path' &&
        (points is! List || points.isEmpty || points.length > maxPathPoints)) {
      issues.add(
        DeclarativeVisualIssue(
          markPath + '.points',
          'Path requires bounded normalized point pairs.',
        ),
      );
    }
    if (points is List) {
      if (points.length > maxPathPoints) {
        issues.add(
          DeclarativeVisualIssue(
            markPath + '.points',
            'Path point limit exceeded.',
          ),
        );
      }
      for (final point in points) {
        if (point is! List ||
            point.length != 2 ||
            point.any((coordinate) => !_normalized(coordinate))) {
          issues.add(
            DeclarativeVisualIssue(
              markPath + '.points',
              'Path coordinates must be normalized pairs.',
            ),
          );
          break;
        }
      }
    }
    final text = mark['text'];
    if (shape == 'text' &&
        (text is! String || text.trim().isEmpty || text.length > 160)) {
      issues.add(
        DeclarativeVisualIssue(
          markPath + '.text',
          'Text marks require 1..160 plain characters.',
        ),
      );
    }
    _walk(mark, markPath, issues, 0, maxDepth);
    return issues;
  }

  static void _checkRequiredGeometry(
    String shape,
    Map<String, Object?> mark,
    String path,
    List<DeclarativeVisualIssue> issues,
  ) {
    final required = switch (shape) {
      'rect' => const <String>{'x', 'y', 'width', 'height'},
      'line' => const <String>{'x', 'y', 'x2', 'y2'},
      'circle' => const <String>{'x', 'y', 'radius'},
      'text' => const <String>{'x', 'y', 'text'},
      'path' => const <String>{'points'},
      _ => const <String>{},
    };
    for (final key in required) {
      if (mark[key] == null) {
        issues.add(
          DeclarativeVisualIssue(
            path + '.' + key,
            'Required shape property is missing.',
          ),
        );
      }
    }
  }
}
