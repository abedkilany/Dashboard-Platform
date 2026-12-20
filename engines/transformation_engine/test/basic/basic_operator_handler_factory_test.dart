import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_operator_handler_factory.dart';
import '../../lib/src/operator_protocol.dart'
    show TransformCellIssueRecord, TransformErrorPageRecord;
import 'support.dart';

void main() {
  group('basic structured handler composition', () {
    test('binds page-producing basic operators and leaves profile unbound', () {
      final handlers = BasicOperatorHandlerFactory.create();

      expect(
        handlers.keys,
        containsAll(<String>[
          'selectColumns',
          'renameColumns',
          'filterRows',
          'sortRows',
          'replaceNulls',
          'removeRowsWithNulls',
          'convertTypes',
          'distinctRows',
          'selectRowsWithErrors',
        ]),
      );
      expect(handlers, isNot(contains('profile')));
      expect(() => handlers.clear(), throwsUnsupportedError);
    });

    test('executes validated projection through the error-aware contract', () {
      final handlers = BasicOperatorHandlerFactory.create();
      final handler = handlers['selectColumns']!;
      final step = TransformStep.structured(
        id: 'project-name',
        operator: 'selectColumns',
        structuredArgs: <String, TransformArgument>{
          'columnIds': ListTransformArgument(<TransformArgument>[
            const ScalarTransformArgument(TextValue('name')),
          ]),
        },
        inputRefs: const <TransformInputRef>[
          TransformInputRef(kind: TransformInputKind.source, id: 'source'),
        ],
      );
      final inputPage = (
        batch: batch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'name', name: 'Name', logicalType: 'text'),
            QueryColumn(id: 'count', name: 'Count', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('alpha'), IntegerValue(4)],
          ],
        ),
        issues: const <TransformCellIssueRecord>[],
      );

      final result = handler(step, <TransformErrorPageRecord>[
        inputPage,
      ], context());
      expect(result, isA<EngineSuccess<TransformErrorPageRecord>>());
      final output = (result as EngineSuccess<TransformErrorPageRecord>).value;
      expect(output.batch.columns.map((column) => column.id), <String>['name']);
      expect(output.batch.rows.single, const <TypedValue>[TextValue('alpha')]);
      expect(output.issues, isEmpty);
    });

    test(
      'turns conversion failures into masked cells and safe issue codes',
      () {
        final handlers = BasicOperatorHandlerFactory.create();
        final handler = handlers['convertTypes']!;
        final step = TransformStep.structured(
          id: 'convert-count',
          operator: 'convertTypes',
          structuredArgs: <String, TransformArgument>{
            'conversions': ListTransformArgument(<TransformArgument>[
              RecordTransformArgument(<String, TransformArgument>{
                'columnId': const ScalarTransformArgument(TextValue('count')),
                'targetType': const ScalarTransformArgument(
                  TextValue('integer'),
                ),
              }),
            ]),
          },
          inputRefs: const <TransformInputRef>[
            TransformInputRef(kind: TransformInputKind.source, id: 'source'),
          ],
        );
        final inputPage = (
          batch: batch(
            columns: const <QueryColumn>[
              QueryColumn(id: 'count', name: 'Count', logicalType: 'text'),
            ],
            rows: const <List<TypedValue>>[
              <TypedValue>[TextValue('not-an-integer')],
            ],
          ),
          issues: const <TransformCellIssueRecord>[],
        );

        final result = handler(step, <TransformErrorPageRecord>[
          inputPage,
        ], context());
        expect(result, isA<EngineSuccess<TransformErrorPageRecord>>());
        final output =
            (result as EngineSuccess<TransformErrorPageRecord>).value;
        expect(output.batch.rows.single, const <TypedValue>[NullValue()]);
        expect(output.issues, const <TransformCellIssueRecord>[
          (rowIndex: 0, columnId: 'count', code: 'conversion.invalid'),
        ]);
      },
    );

    test('rejects unknown structured fields without exposing raw details', () {
      final handler = BasicOperatorHandlerFactory.create()['selectColumns']!;
      final step = TransformStep.structured(
        id: 'project-name',
        operator: 'selectColumns',
        structuredArgs: <String, TransformArgument>{
          'columnIds': ListTransformArgument(<TransformArgument>[
            const ScalarTransformArgument(TextValue('name')),
          ]),
          'unexpected': const ScalarTransformArgument(TextValue('private')),
        },
        inputRefs: const <TransformInputRef>[
          TransformInputRef(kind: TransformInputKind.source, id: 'source'),
        ],
      );

      final result = handler(step, <TransformErrorPageRecord>[
        (
          batch: batch(columns: integerColumn, rows: integerRows),
          issues: const <TransformCellIssueRecord>[],
        ),
      ], context());
      expect(result, isA<EngineFailed<TransformErrorPageRecord>>());
      final failure =
          (result as EngineFailed<TransformErrorPageRecord>).failure;
      expect(failure.code, 'transform.unknown_argument');
      expect(failure.message, 'Transformation operator failed.');
      expect(failure.message, isNot(contains('private')));
    });
  });
}
