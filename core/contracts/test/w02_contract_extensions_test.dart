import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('W02-C01 V2 distinguishes view and paging from unknown legacy', () {
    final table = SchemaTable(
      id: 'table-1',
      physicalName: 'dbo.fixture',
      columns: const [],
      objectKind: SchemaObjectKind.view,
    );
    SchemaSnapshot snapshot(int version) => SchemaSnapshot(
      sourceId: 'source',
      databaseId: 'database',
      tables: [table],
      columns: const [],
      keys: const [],
      revision: 1,
      fingerprint: 'fixture-fingerprint',
      schemaVersion: version,
      visibility: SchemaVisibility.authorizedSubset,
      nextCursor: 'opaque-page',
    );
    expect(snapshot(2).tables.single.objectKind, SchemaObjectKind.view);
    expect(snapshot(2).nextCursor, 'opaque-page');
    expect(() => snapshot(1), throwsArgumentError);
    expect(() => snapshot(3), throwsArgumentError);
  });

  test('W02-C02 ordered nested args and source/step refs remain immutable', () {
    final members = <TransformArgument>[
      const ScalarTransformArgument(TextValue('column-a')),
      const ScalarTransformArgument(TextValue('column-b')),
    ];
    final step = TransformStep.structured(
      id: 'group',
      operator: 'group',
      structuredArgs: {'columns': ListTransformArgument(members)},
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.source, id: 'input-a'),
      ],
    );
    members.clear();
    final join = TransformStep.structured(
      id: 'join',
      operator: 'join',
      structuredArgs: const {},
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.step, id: 'group'),
        TransformInputRef(kind: TransformInputKind.source, id: 'input-b'),
      ],
    );
    final plan = TransformPlan(
      steps: [step, join],
      revision: 1,
      schemaVersion: 2,
      declaredInputs: const ['input-a', 'input-b'],
    );
    final columns = step.structuredArgs['columns']! as ListTransformArgument;
    expect(columns.values, hasLength(2));
    final refs = plan.steps.last.inputRefs.map((ref) => ref.id);
    expect(refs, ['group', 'input-b']);
    expect(() => columns.values.clear(), throwsUnsupportedError);
  });

  test('W02-C03 rejects forward refs, binary values and excessive depth', () {
    final step = TransformStep.structured(
      id: 'a',
      operator: 'select',
      structuredArgs: const {},
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.step, id: 'future'),
      ],
    );
    expect(
      () => TransformPlan(steps: [step], revision: 1, schemaVersion: 2),
      throwsArgumentError,
    );
    expect(
      () {
        final binary = ScalarTransformArgument(BinaryValue([1]));
        return TransformStep.structured(
          id: 'binary',
          operator: 'select',
          structuredArgs: {'value': binary},
          inputRefs: const [],
        );
      },
      throwsArgumentError,
    );
    TransformArgument deep = const ScalarTransformArgument(NullValue());
    for (var index = 0; index < 9; index++) {
      deep = ListTransformArgument([deep]);
    }
    expect(
      () => TransformStep.structured(
        id: 'deep',
        operator: 'select',
        structuredArgs: {'value': deep},
        inputRefs: const [],
      ),
      throwsArgumentError,
    );
  });

  test('W02-C04 legacy and structured plan versions cannot be mixed', () {
    final legacy = TransformStep(id: 'legacy', operator: 'select', args: {});
    expect(TransformPlan(steps: [legacy], revision: 1).schemaVersion, 1);
    expect(
      () => TransformPlan(steps: [legacy], revision: 1, schemaVersion: 2),
      throwsArgumentError,
    );
  });

  test(
    'W02-C05 unknown/cross-label privacy and malformed refs fail closed',
    () {
      const unknown = SourcePrivacyLabel.unknown;
      const public = SourcePrivacyLabel.public;
      const internal = SourcePrivacyLabel.internal;
      const confidential = SourcePrivacyLabel.confidential;
      expect(privacyLabelsMayMix(unknown, unknown), isFalse);
      expect(privacyLabelsMayMix(public, internal), isFalse);
      expect(privacyLabelsMayMix(confidential, confidential), isTrue);
      expect(() => PermissionGrantRef(''), throwsArgumentError);
      QueryResultRef createRef() => QueryResultRef('not-a-registered-format');
      expect(createRef, returnsNormally);
      // Shape validity is not registry validity. D02/D03 must author tests
      // rejecting a well-shaped but unregistered reference through the ports.
    },
  );
}
