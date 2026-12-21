import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

const _generation = SourceGenerationStamp(
  projectId: 'fixture-project',
  profileId: 'fixture-profile',
  incarnationId: '0123456789abcdef0123456789abcdef',
  profileRevision: 1,
  sourceId: 'fixture-source',
);

void main() {
  final checkedAt = DateTime.utc(2026, 1, 1);
  test('W02-C06 grant snapshot rejects expiry beyond bounded lifetime', () {
    PermissionGrantSnapshot snapshot(Duration lifetime) =>
        PermissionGrantSnapshot(
          ref: PermissionGrantRef('fixture_grant_ref_001'),
          session: const SessionRef('fixture-session'),
          generation: _generation,
          principalId: 'fixture-principal',
          roleId: null,
          scope: RequiredScope(
            schemaVersion: 1,
            resource: const SecurityResource(
              kind: 'table',
              id: 'fixture-table',
            ),
            operations: const [ReadPermissionOperations.previewRead],
          ),
          policyRevision: 1,
          grantRevision: 1,
          checkedAt: checkedAt,
          expiresAt: checkedAt.add(lifetime),
        );
    expect(snapshot(const Duration(seconds: 30)).grantRevision, 1);
    expect(() => snapshot(const Duration(seconds: 31)), throwsArgumentError);
  });

  test('W02-C07 a continuation is incomplete, even without partial flag', () {
    final source = QuerySourceProvenance(
      generation: _generation,
      schemaRevision: 1,
      privacy: SourcePrivacyStamp(
        generation: _generation,
        label: SourcePrivacyLabel.internal,
        policyRevision: 1,
        labelRevision: 1,
        purposeId: 'fixture-purpose',
        audienceId: 'fixture-audience',
        evidenceId: 'fixture-evidence',
      ),
      grants: [PermissionGrantRef('fixture_grant_ref_001')],
    );
    QueryResultLease lease(Set<String> columns) => QueryResultLease(
      ref: QueryResultRef('fixture_result_ref_001'),
      requestId: 'fixture-request',
      projectId: 'fixture-project',
      principalId: 'fixture-principal',
      roleId: null,
      modelRevision: 1,
      sources: [source],
      authorizedColumnIds: columns,
      batch: QueryBatch(
        columns: const [
          QueryColumn(id: 'column-a', name: 'A', logicalType: 'integer'),
        ],
        rows: const [],
        continuation: 'next-fixture-page',
        partial: false,
      ),
      measuredBytes: 128,
      expiresAt: checkedAt.add(const Duration(seconds: 30)),
    );
    expect(lease({'column-a'}).complete, isFalse);
    expect(() => lease({'column-b'}), throwsArgumentError);
  });
}
