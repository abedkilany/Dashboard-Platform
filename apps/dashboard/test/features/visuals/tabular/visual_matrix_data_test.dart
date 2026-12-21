import 'package:dashboard_app/features/visuals/tabular/visual_matrix_data.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

VisualData _matrixData({
  String state = 'ready',
  bool complete = true,
  bool includeTotals = true,
  List<Object?> issues = const <Object?>[],
  bool empty = false,
}) => VisualData(
  schemaVersion: 1,
  fields: <String, Object?>{
    'visualSchema': 1,
    'kind': 'matrix',
    'state': state,
    'complete': complete,
    'rowHeaders': empty
        ? const <TypedValue>[]
        : const <TypedValue>[TextValue('North')],
    'columnHeaders': empty
        ? const <TypedValue>[]
        : const <TypedValue>[TextValue('Q1')],
    'cells': empty
        ? const <List<TypedValue>>[]
        : const <List<TypedValue>>[
            <TypedValue>[DecimalValue('12.5')],
          ],
    if (includeTotals)
      'rowTotals': empty
          ? const <TypedValue>[]
          : const <TypedValue>[DecimalValue('12.5')],
    if (includeTotals)
      'columnTotals': empty
          ? const <TypedValue>[]
          : const <TypedValue>[DecimalValue('12.5')],
    if (includeTotals)
      'grandTotal': empty ? const NullValue() : const DecimalValue('12.5'),
    'aggregation': 'sum',
    'issues': issues,
    'sourcePageCount': 1,
  },
);

void main() {
  group('matrix visual data parser', () {
    test('accepts only the complete typed visual schema', () {
      final result = MatrixViewData.fromVisualData(_matrixData());

      expect(result.complete, isTrue);
      expect(result.aggregation, 'sum');
      expect(result.cells.single.single, const DecimalValue('12.5'));
      expect(result.grandTotal, const DecimalValue('12.5'));
    });

    test(
      'accepts an explicit empty matrix without totals for absent groups',
      () {
        final result = MatrixViewData.fromVisualData(
          _matrixData(state: 'empty', empty: true),
        );

        expect(result.complete, isTrue);
        expect(result.rowHeaders, isEmpty);
        expect(result.columnHeaders, isEmpty);
        expect(result.rowTotals, isEmpty);
        expect(result.grandTotal, const NullValue());
      },
    );

    test('rejects partial data that could expose misleading totals', () {
      expect(
        () => MatrixViewData.fromVisualData(
          _matrixData(state: 'partial', complete: false, includeTotals: false),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('complete matrix rejects masked error provenance', () {
      expect(
        () => MatrixViewData.fromVisualData(
          _matrixData(
            issues: const <Object?>[
              <String, Object?>{
                'rowIndex': 0,
                'columnId': 'amount',
                'code': 'operator.error',
              },
            ],
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects invalid matrix shapes and states', () {
      final malformed = _matrixData().fields;
      expect(
        () => MatrixViewData.fromVisualData(
          VisualData(
            schemaVersion: 1,
            fields: <String, Object?>{...malformed, 'state': 'mystery'},
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MatrixViewData.fromVisualData(
          VisualData(
            schemaVersion: 1,
            fields: <String, Object?>{
              ...malformed,
              'cells': const <List<TypedValue>>[],
            },
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
