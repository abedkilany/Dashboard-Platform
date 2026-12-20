import 'package:dashboard_app/features/visuals/tabular/visual_table_data.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

VisualData _tableData({
  String state = 'ready',
  bool complete = true,
  List<List<TypedValue>>? rows,
  List<Object?> issues = const <Object?>[],
}) => VisualData(
  schemaVersion: 1,
  fields: <String, Object?>{
    'visualSchema': 1,
    'kind': 'table',
    'state': state,
    'complete': complete,
    'columns': const <QueryColumn>[
      QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
    ],
    'rows':
        rows ??
        const <List<TypedValue>>[
          <TypedValue>[DecimalValue('12.5')],
        ],
    'warnings': const <String>[],
    'wasCapped': state == 'partial',
    'sourcePageCount': 1,
    'issues': issues,
  },
);

void main() {
  group('table visual data parser', () {
    test('accepts authorized typed columns and rows', () {
      final result = TableViewData.fromVisualData(_tableData());

      expect(result.batch.columns.single.id, 'amount');
      expect(result.batch.rows.single.single, const DecimalValue('12.5'));
      expect(result.batch.partial, isFalse);
    });

    test('preserves partial status without inventing completion', () {
      final result = TableViewData.fromVisualData(
        _tableData(state: 'partial', complete: false),
      );

      expect(result.batch.partial, isTrue);
      expect(result.wasCapped, isTrue);
    });

    test('preserves a complete empty result as an empty state', () {
      final result = TableViewData.fromVisualData(
        _tableData(state: 'empty', rows: const <List<TypedValue>>[]),
      );

      expect(result.batch.rows, isEmpty);
      expect(result.batch.partial, isFalse);
    });

    test('retains safe masked cell issues for accessible rendering', () {
      final result = TableViewData.fromVisualData(
        _tableData(
          rows: const <List<TypedValue>>[
            <TypedValue>[NullValue()],
          ],
          issues: const <Object?>[
            <String, Object?>{
              'rowIndex': 0,
              'columnId': 'amount',
              'code': 'conversion.invalid',
            },
          ],
        ),
      );

      expect(result.issues.single.rowIndex, 0);
      expect(result.issues.single.columnId, 'amount');
      expect(result.issues.single.code, 'conversion.invalid');
    });

    test('rejects unbounded, mismatched, and contradictory payloads', () {
      final goodFields = _tableData().fields;
      expect(
        () => TableViewData.fromVisualData(
          VisualData(
            schemaVersion: 1,
            fields: <String, Object?>{...goodFields, 'rows': <Object?>[]},
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => TableViewData.fromVisualData(
          VisualData(
            schemaVersion: 1,
            fields: <String, Object?>{
              ...goodFields,
              'state': 'partial',
              'complete': true,
            },
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => TableViewData.fromVisualData(
          VisualData(
            schemaVersion: 1,
            fields: <String, Object?>{
              ...goodFields,
              'rows': const <List<TypedValue>>[
                <TypedValue>[TextValue('too wide'), TextValue('extra')],
              ],
            },
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => TableViewData.fromVisualData(
          _tableData(
            issues: const <Object?>[
              <String, Object?>{
                'rowIndex': 0,
                'columnId': 'amount',
                'code': 'conversion.invalid',
              },
            ],
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
