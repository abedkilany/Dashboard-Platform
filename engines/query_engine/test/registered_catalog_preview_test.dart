import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/current_query_authority_resolver.dart';
import 'package:dashboard_query_engine/src/registered_catalog_preview.dart';
import 'package:test/test.dart';

void main() {
  test('preview issuer rejects caller-created continuation cursors', () async {
    final generation = SourceGenerationStamp(
      projectId: 'project-1', profileId: 'profile-1',
      incarnationId: '0123456789abcdef0123456789abcdef',
      profileRevision: 1, sourceId: 'source-1',
    );
    final context = OperationContext(
      correlationId: 'preview-test', cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      projectId: 'project-1', principalId: 'principal-1', roleId: 'role-1',
      sourceScope: const ['source-1'], modelRevision: 3,
    );
    final schema = SchemaSnapshot(
      sourceId: 'source-1', databaseId: 'database-1',
      tables: [SchemaTable(id: 'table-1', physicalName: 'table', columns: const [
        SchemaColumn(id: 'column-1', physicalName: 'column', logicalType: 'text', nullable: true),
      ])],
      columns: const [], keys: const [], revision: 4, fingerprint: 'fingerprint-1',
      schemaVersion: 2, visibility: SchemaVisibility.authorizedSubset,
    );
    final authority = CurrentQueryAuthority(
      session: const SessionRef('session-1'), generation: generation,
      schema: schema, grants: const [],
      privacy: SourcePrivacyStamp(
        generation: generation, label: SourcePrivacyLabel.internal,
        policyRevision: 1, labelRevision: 1, purposeId: 'preview',
        audienceId: 'analyst', evidenceId: 'evidence-1',
      ),
    );
    final resolver = CurrentQueryAuthorityResolver(
      resolveGeneration: (session, context) async => EngineResult.success(generation),
      resolveSchema: (session, generation, databaseId, tableIds, context) async =>
          EngineResult.success(schema),
      authorization: _NoAuthorization(),
      resolvePrivacy: (generation, context) async => EngineResult.success(authority.privacy),
    );
    final registry = RegisteredCatalogPreviews(authorityResolver: resolver);
    final plan = QueryPlan(
      sourceScopes: const ['source-1'],
      ast: RelationalQueryAst(schemaVersion: 2, fields: const {
        'op': 'project', 'input': {'op': 'scan', 'tableId': 'table-1'},
        'columns': ['column-1'],
      }),
      parameterValues: const [], projection: const ['column-1'],
      filters: const [], aggregates: const [], order: const [], limit: 10,
      securityScope: const SecurityScope(principalId: 'principal-1', roleId: 'role-1'),
      revision: 3,
    );
    final result = await registry.issueCatalogPreview(
      canonicalPlan: plan, session: const SessionRef('session-1'),
      generation: generation, databaseId: 'database-1', tableId: 'table-1',
      projection: const ['column-1'], page: const PageRequest(limit: 10, cursor: 'forged'),
      authority: authority, context: context,
    );
    expect(result, isA<EngineFailed<AuthorizedPlan>>());
  });
}

final class _NoAuthorization implements PermissionAuthorizationPort {
  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session, RequiredScope required, OperationContext context,
  ) async => const EngineResult.failure(EngineFailure(
    code: 'test.denied', message: 'No authority.',
  ));

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant, OperationContext context,
  ) async => const EngineResult.failure(EngineFailure(
    code: 'test.denied', message: 'No authority.',
  ));
}
