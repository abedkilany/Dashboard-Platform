import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/registered_query_derivation.dart';
import 'package:test/test.dart';

void main() {
  test('snapshots ordered page chains for a declared input', () {
    final result = RegisteredQueryDerivation.snapshotInputs(
      identity: TransformPlanIdentity(
        pipelineId: 'pipeline-1',
        revision: 2,
        schemaVersion: 2,
      ),
      plan: _plan(),
      declaredInputs: <String, List<QueryResultRef>>{
        'source-1': <QueryResultRef>[
          QueryResultRef('opaque_result_reference_page_001'),
          QueryResultRef('opaque_result_reference_page_002'),
        ],
      },
    );

    expect(result, isA<EngineSuccess<Map<String, List<QueryResultRef>>>>());
    final inputs =
        (result as EngineSuccess<Map<String, List<QueryResultRef>>>).value;
    expect(inputs['source-1']!.map((ref) => ref.value), <String>[
      'opaque_result_reference_page_001',
      'opaque_result_reference_page_002',
    ]);
  });
}

TransformPlan _plan() => TransformPlan(
  schemaVersion: 2,
  revision: 2,
  declaredInputs: const <String>['source-1'],
  steps: <TransformStep>[
    TransformStep.structured(
      id: 'step-1',
      operator: 'selectColumns',
      structuredArgs: const <String, TransformArgument>{},
      inputRefs: const <TransformInputRef>[
        TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
      ],
    ),
  ],
);
