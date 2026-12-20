import 'package:dashboard_app/features/visuals/tabular/conditional_cell_style_resolver.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

Map<String, Object?> _rule({
  required String id,
  required String columnId,
  required int priority,
  required String operatorName,
  Object? threshold,
  Map<String, Object?> style = const <String, Object?>{'fillColor': '#FF0000'},
}) => <String, Object?>{
  'id': id,
  'columnId': columnId,
  'priority': priority,
  'operator': operatorName,
  if (threshold != null) 'threshold': threshold,
  'style': style,
};

VisualStyle _style(List<Object?> rules) => VisualStyle(
  schemaVersion: 1,
  fields: <String, Object?>{'match': 'first', 'rules': rules},
);

void main() {
  group('conditional cell style resolver', () {
    test('uses typed first-match rules and ignores unbound columns', () {
      final resolve = compileConditionalCellStyles(
        _style(<Object?>[
          _rule(
            id: 'second',
            columnId: 'amount',
            priority: 20,
            operatorName: 'greaterThan',
            threshold: <String, Object?>{'type': 'integer', 'value': 2},
            style: const <String, Object?>{'fillColor': '#0000FF'},
          ),
          _rule(
            id: 'first',
            columnId: 'amount',
            priority: 10,
            operatorName: 'greaterThan',
            threshold: <String, Object?>{'type': 'decimal', 'value': '2.50'},
            style: const <String, Object?>{'fillColor': '#00FF00'},
          ),
        ]),
      );

      expect(
        resolve('amount', const DecimalValue('2.5001'))?.fillColor,
        '#00FF00',
      );
      expect(resolve('private', const DecimalValue('2.5001')), isNull);
      expect(resolve('amount', const NullValue()), isNull);
    });

    test(
      'preserves input order for equal priorities and matches null only',
      () {
        final resolve = compileConditionalCellStyles(
          _style(<Object?>[
            _rule(
              id: 'first',
              columnId: 'value',
              priority: 1,
              operatorName: 'isNull',
              style: const <String, Object?>{'textColor': '#123456'},
            ),
            _rule(
              id: 'second',
              columnId: 'value',
              priority: 1,
              operatorName: 'isNull',
              style: const <String, Object?>{'textColor': '#654321'},
            ),
          ]),
        );

        expect(resolve('value', const NullValue())?.textColor, '#123456');
        expect(resolve('value', const IntegerValue(0)), isNull);
      },
    );

    test('rejects arbitrary code, unknown fields, bad colors, and over 64 per column', () {
      expect(
        () => compileConditionalCellStyles(
          _style(<Object?>[
            <String, Object?>{
              ..._rule(
                id: 'unsafe',
                columnId: 'amount',
                priority: 0,
                operatorName: 'isNull',
              ),
              'script': 'execute()',
            },
          ]),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => compileConditionalCellStyles(
          _style(<Object?>[
            _rule(
              id: 'bad-color',
              columnId: 'amount',
              priority: 0,
              operatorName: 'isNull',
              style: const <String, Object?>{'fillColor': 'red'},
            ),
          ]),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => compileConditionalCellStyles(
          _style(
            List<Object?>.generate(
              65,
              (index) => _rule(
                id: 'rule-$index',
                columnId: 'amount',
                priority: index,
                operatorName: 'isNull',
              ),
            ),
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects oversized decimal thresholds', () {
      expect(
        () => compileConditionalCellStyles(
          _style(<Object?>[
            _rule(
              id: 'too-wide',
              columnId: 'amount',
              priority: 0,
              operatorName: 'equal',
              threshold: <String, Object?>{
                'type': 'decimal',
                'value': List<String>.filled(513, '9').join(),
              },
            ),
          ]),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
