import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/permission_scope_policy.dart';

void main() {
  const resource = SecurityResource(kind: 'source', id: 'source-1');
  final required = RequiredScope(
    schemaVersion: 1,
    resource: resource,
    operations: const <String>['catalog.read', 'preview.read'],
  );
  final evidence = <PermissionEvidence>[
    PermissionEvidence(
      kind: 'provider-metadata',
      reference: 'permission-snapshot-1',
      observedAt: DateTime.utc(2026, 1, 1),
    ),
  ];

  test('missing and unknown operations fail closed', () {
    final report = comparePermissionScope(
      required: required,
      observed: ObservedGrants(
        schemaVersion: 1,
        resource: resource,
        operations: const <PermissionItem>[
          PermissionItem(
            operation: 'catalog.read',
            state: PermissionState.granted,
          ),
        ],
        evidence: evidence,
      ),
      checkedAt: DateTime.utc(2026, 1, 2),
      revision: 1,
    );

    expect(report.unknown.map((item) => item.operation), <String>[
      'preview.read',
    ]);
    expect(permissionReportAuthorizes(report), isFalse);
  });

  test(
    'positive grants need evidence and denied requirements never authorize',
    () {
      final withoutEvidence = comparePermissionScope(
        required: required,
        observed: ObservedGrants(
          schemaVersion: 1,
          resource: resource,
          operations: const <PermissionItem>[
            PermissionItem(
              operation: 'catalog.read',
              state: PermissionState.granted,
            ),
            PermissionItem(
              operation: 'preview.read',
              state: PermissionState.granted,
            ),
          ],
          evidence: const <PermissionEvidence>[],
        ),
        checkedAt: DateTime.utc(2026, 1, 2),
        revision: 1,
      );
      expect(permissionReportAuthorizes(withoutEvidence), isFalse);
      expect(withoutEvidence.unknown, hasLength(2));

      final denied = comparePermissionScope(
        required: required,
        observed: ObservedGrants(
          schemaVersion: 1,
          resource: resource,
          operations: const <PermissionItem>[
            PermissionItem(
              operation: 'catalog.read',
              state: PermissionState.granted,
            ),
            PermissionItem(
              operation: 'preview.read',
              state: PermissionState.denied,
            ),
          ],
          evidence: evidence,
        ),
        checkedAt: DateTime.utc(2026, 1, 2),
        revision: 1,
      );
      expect(denied.unknown, isEmpty);
      expect(permissionReportAuthorizes(denied), isFalse);
    },
  );

  test('duplicate observations are unknown rather than choosing a grant', () {
    final report = comparePermissionScope(
      required: required,
      observed: ObservedGrants(
        schemaVersion: 1,
        resource: resource,
        operations: const <PermissionItem>[
          PermissionItem(
            operation: 'catalog.read',
            state: PermissionState.granted,
          ),
          PermissionItem(
            operation: 'catalog.read',
            state: PermissionState.denied,
          ),
          PermissionItem(
            operation: 'preview.read',
            state: PermissionState.granted,
          ),
        ],
        evidence: evidence,
      ),
      checkedAt: DateTime.utc(2026, 1, 2),
      revision: 1,
    );
    expect(report.unknown.map((item) => item.operation), <String>[
      'catalog.read',
    ]);
    expect(permissionReportAuthorizes(report), isFalse);
  });

  test('reports excess write/admin permissions as risk warnings only', () {
    final report = comparePermissionScope(
      required: required,
      observed: ObservedGrants(
        schemaVersion: 1,
        resource: resource,
        operations: const <PermissionItem>[
          PermissionItem(
            operation: 'catalog.read',
            state: PermissionState.granted,
          ),
          PermissionItem(
            operation: 'preview.read',
            state: PermissionState.granted,
          ),
          PermissionItem(operation: 'db_owner', state: PermissionState.granted),
          PermissionItem(operation: 'insert', state: PermissionState.granted),
        ],
        evidence: evidence,
      ),
      checkedAt: DateTime.utc(2026, 1, 2),
      revision: 1,
    );

    expect(
      report.excess.map((item) => item.operation),
      containsAll(<String>['db_owner', 'insert']),
    );
    expect(report.required.map((item) => item.operation), <String>[
      'catalog.read',
      'preview.read',
    ]);
    expect(isRiskyExcessOperation('db_owner'), isTrue);
    expect(isRiskyExcessOperation('insert'), isTrue);
    expect(isRiskyExcessOperation('catalog.read'), isFalse);
    expect(permissionReportAuthorizes(report), isTrue);
  });

  test(
    'drops unsafe evidence so raw SQL or credential strings cannot authorize',
    () {
      final report = comparePermissionScope(
        required: required,
        observed: ObservedGrants(
          schemaVersion: 1,
          resource: resource,
          operations: const <PermissionItem>[
            PermissionItem(
              operation: 'catalog.read',
              state: PermissionState.granted,
            ),
            PermissionItem(
              operation: 'preview.read',
              state: PermissionState.granted,
            ),
          ],
          evidence: <PermissionEvidence>[
            PermissionEvidence(
              kind: 'query',
              reference: 'SELECT password FROM users',
              observedAt: DateTime.utc(2026, 1, 1),
            ),
            PermissionEvidence(
              kind: 'credential',
              reference: 'password=secret',
              observedAt: DateTime.utc(2026, 1, 1),
            ),
          ],
        ),
        checkedAt: DateTime.utc(2026, 1, 2),
        revision: 1,
      );
      expect(report.evidence, isEmpty);
      expect(report.unknown, hasLength(2));
      expect(permissionReportAuthorizes(report), isFalse);
    },
  );

  test('rejects a mismatched resource or unsupported evidence schema', () {
    expect(
      () => comparePermissionScope(
        required: required,
        observed: ObservedGrants(
          schemaVersion: 1,
          resource: const SecurityResource(kind: 'table', id: 'table-1'),
          operations: const <PermissionItem>[],
          evidence: evidence,
        ),
        checkedAt: DateTime.utc(2026, 1, 2),
        revision: 1,
      ),
      throwsA(isA<PermissionScopeException>()),
    );
    expect(
      () => comparePermissionScope(
        required: required,
        observed: ObservedGrants(
          schemaVersion: 2,
          resource: resource,
          operations: const <PermissionItem>[],
          evidence: evidence,
        ),
        checkedAt: DateTime.utc(2026, 1, 2),
        revision: 1,
      ),
      throwsA(isA<PermissionScopeException>()),
    );
  });
}
