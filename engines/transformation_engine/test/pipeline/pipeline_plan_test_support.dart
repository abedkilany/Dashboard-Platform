import 'package:dashboard_contracts/dashboard_contracts.dart';

TransformPlan singleSelectPlan() => TransformPlan(
  schemaVersion: 2,
  revision: 0,
  declaredInputs: const ['Source'],
  steps: [
    TransformStep.structured(
      id: 'selected',
      operator: 'selectColumns',
      structuredArgs: {
        'columnIds': ListTransformArgument([
          const ScalarTransformArgument(TextValue('amount')),
        ]),
      },
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.source, id: 'Source'),
      ],
    ),
  ],
);
