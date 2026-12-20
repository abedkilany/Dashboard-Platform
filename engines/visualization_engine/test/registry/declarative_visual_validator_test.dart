import 'package:dashboard_visualization_engine/src/registry/declarative_visual_validator.dart';
import 'package:test/test.dart';

void main() {
  test('accepts only bounded built-in declarative marks', () {
    final valid = DeclarativeVisualValidator.validate(
      <String, Object?>{
        'schemaVersion': 1,
        'profile': 'basic_marks_v1',
        'accessibilityLabel': 'Sales comparison',
        'encodings': <String, Object?>{'x': 'category', 'y': 'value'},
        'marks': <Object?>[
          <String, Object?>{
            'shape': 'circle',
            'x': 0.5,
            'y': 0.5,
            'radius': 0.2,
            'fill': '#123ABC',
            'columnRole': 'value',
          },
        ],
      },
      boundRoles: <String>{'category', 'value'},
    );
    expect(valid.isValid, isTrue);
  });

  test('rejects unknown version/profile/marks and invalid geometry/colors', () {
    final invalid = DeclarativeVisualValidator.validate(
      <String, Object?>{
        'schemaVersion': 2,
        'profile': 'downloaded_visual',
        'accessibilityLabel': '',
        'encodings': <String, Object?>{'z': 'missing'},
        'marks': <Object?>[
          <String, Object?>{
            'shape': 'webgl',
            'x': double.infinity,
            'points': <Object?>[
              <double>[0, 0],
              <double>[2, 0],
            ],
            'fill': 'url(http://example.invalid)',
          },
        ],
      },
      boundRoles: <String>{'category'},
    );
    expect(invalid.isValid, isFalse);
  });

  test('rejects scripts, urls, unknown fields and excessive depth', () {
    final invalid = DeclarativeVisualValidator.validate(
      <String, Object?>{
        'schemaVersion': 1,
        'profile': 'basic_marks_v1',
        'accessibilityLabel': 'Unsafe',
        'encodings': <String, Object?>{'x': 'category'},
        'marks': <Object?>[
          <String, Object?>{
            'shape': 'text',
            'text': 'javascript:alert(1)',
            'columnRole': 'unbound',
            'script': 'run',
            'unknownProperty': true,
          },
        ],
      },
      boundRoles: <String>{'category'},
    );
    expect(invalid.isValid, isFalse);
  });
}
