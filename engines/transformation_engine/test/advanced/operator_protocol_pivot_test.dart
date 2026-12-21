import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

TransformStep _pivotStep(Map<String, TransformArgument> args) =>
    TransformStep.structured(
      id: 'pivot-step',
      operator: 'pivot',
      structuredArgs: args,
      inputRefs: const <TransformInputRef>[
        TransformInputRef(kind: TransformInputKind.source, id: 'Source'),
      ],
    );

Map<String, TransformArgument> _requiredPivotArgs() =>
    <String, TransformArgument>{
      'keyColumnIds': ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('region')),
      ]),
      'pivotColumnId': const ScalarTransformArgument(TextValue('period')),
      'valueColumnId': const ScalarTransformArgument(TextValue('amount')),
      'maxPivotColumns': const ScalarTransformArgument(IntegerValue(4)),
    };

void main() {
  final descriptor = TransformOperatorCatalog.forId('pivot')!;

  test('pivot descriptor accepts legacy dynamic args without pivotValues', () {
    expect(descriptor.validate(_pivotStep(_requiredPivotArgs())), isNull);
  });

  test('pivot descriptor accepts an optional list of typed scalar values', () {
    final args = _requiredPivotArgs()
      ..['pivotValues'] = ListTransformArgument(const <TransformArgument>[
        ScalarTransformArgument(TextValue('Feb')),
        ScalarTransformArgument(NullValue()),
        ScalarTransformArgument(IntegerValue(2)),
      ]);

    expect(descriptor.validate(_pivotStep(args)), isNull);
  });

  test('pivot descriptor rejects malformed pivotValues list shapes', () {
    final nonScalar = _requiredPivotArgs()
      ..['pivotValues'] = ListTransformArgument(<TransformArgument>[
        RecordTransformArgument(<String, TransformArgument>{}),
      ]);
    final nestedList = _requiredPivotArgs()
      ..['pivotValues'] = ListTransformArgument(<TransformArgument>[
        ListTransformArgument(<TransformArgument>[
          const ScalarTransformArgument(TextValue('Feb')),
        ]),
      ]);
    final scalar = _requiredPivotArgs()
      ..['pivotValues'] = const ScalarTransformArgument(TextValue('Feb'));

    for (final args in <Map<String, TransformArgument>>[
      nonScalar,
      nestedList,
      scalar,
    ]) {
      expect(
        descriptor.validate(_pivotStep(args)),
        'plan.invalidOperatorArgument',
      );
    }
  });
}
