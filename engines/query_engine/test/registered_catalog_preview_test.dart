import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/current_query_authority_resolver.dart';
import 'package:dashboard_query_engine/src/provider_execute_frame_binder.dart';
import 'package:dashboard_query_engine/src/registered_catalog_preview.dart';
import 'package:test/test.dart';

void main() {
  test('preview issuer rejects caller-created continuation cursors', () async {
    final generation = SourceGenerationStamp(
      projectId: 'project-1',
      profileId: 'profile-1',
      incarnationId: '0123456789abcdef0123456789abcdef',
      profileRevision: 1,
      sourceId: 'source-1',
    );
    final context = OperationContext(
      correlationId: 'preview-test',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      projectId: 'project-1',
      principalId: 'principal-1',
      roleId: 'role-1',
      sourceScope: const ['source-1'],
      modelRevision: 3,
    );
    final schema = SchemaSnapshot(
      sourceId: 'source-1',
      databaseId: 'database-1',
      tables: [
        SchemaTable(
          id: 'table-1',
          physicalName: 'table',
          columns: const [
            SchemaColumn(
              id: 'column-1',
              physicalName: 'column',
              logicalType: 'text',
              nullable: true,
            ),
          ],
        ),
      ],
      columns: const [],
      keys: const [],
      revision: 4,
      fingerprint: 'fingerprint-1',
      schemaVersion: 2,
      visibility: SchemaVisibility.authorizedSubset,
    );
    final authority = CurrentQueryAuthority(
      session: const SessionRef('session-1'),
      generation: generation,
      schema: schema,
      grants: const [],
      privacy: SourcePrivacyStamp(
        generation: generation,
        label: SourcePrivacyLabel.internal,
        policyRevision: 1,
        labelRevision: 1,
        purposeId: 'preview',
        audienceId: 'analyst',
        evidenceId: 'evidence-1',
      ),
    );
    final resolver = CurrentQueryAuthorityResolver(
      resolveGeneration: (session, context) async =>
          EngineResult.success(generation),
      resolveSchema: (
        session,
        generation,
        databaseId,
        tableIds,
        context,
      ) async => EngineResult.success(schema),
      authorization: _NoAuthorization(),
      resolvePrivacy: (generation, context) async =>
          EngineResult.success(authority.privacy),
    );
    final registry = RegisteredCatalogPreviews(authorityResolver: resolver);
    final plan = QueryPlan(
      sourceScopes: const ['source-1'],
      ast: RelationalQueryAst(
        schemaVersion: 2,
        fields: const {
          'op': 'project',
          'input': {'op': 'scan', 'tableId': 'table-1'},
          'columns': ['column-1'],
        },
      ),
      parameterValues: const [],
      projection: const ['column-1'],
      filters: const [],
      aggregates: const [],
      order: const [],
      limit: 10,
      securityScope: const SecurityScope(
        principalId: 'principal-1',
        roleId: 'role-1',
      ),
      revision: 3,
    );
    final result = await registry.issueCatalogPreview(
      canonicalPlan: plan,
      session: const SessionRef('session-1'),
      generation: generation,
      databaseId: 'database-1',
      tableId: 'table-1',
      projection: const ['column-1'],
      page: const PageRequest(limit: 10, cursor: 'forged'),
      authority: authority,
      context: context,
    );
    expect(result, isA<EngineFailed<AuthorizedPlan>>());
  });

  test(
    'provider binding preserves preview.read and its registered plan',
    () async {
      final now = DateTime.now().toUtc();
      final generation = SourceGenerationStamp(
        projectId: 'project-1',
        profileId: 'profile-1',
        incarnationId: '0123456789abcdef0123456789abcdef',
        profileRevision: 1,
        sourceId: 'source-1',
      );
      const session = SessionRef('preview-session-1');
      final context = OperationContext(
        correlationId: 'preview-provider',
        requestId: 'preview-provider-1',
        cancellation: CancellationToken(),
        deadline: now.add(const Duration(seconds: 8)),
        projectId: 'project-1',
        principalId: 'principal-1',
        roleId: 'role-1',
        sourceScope: const <String>['source-1'],
        modelRevision: 3,
        budget: const ExecutionBudget(
          maxRows: 10,
          maxBytes: 128 * 1024,
          timeout: Duration(seconds: 10),
          maxConcurrency: 1,
        ),
      );
      final schema = SchemaSnapshot(
        schemaVersion: 2,
        sourceId: 'source-1',
        databaseId: 'database-1',
        tables: <SchemaTable>[
          SchemaTable(
            id: 'table-1',
            physicalName: 'Orders',
            objectKind: SchemaObjectKind.table,
            columns: const <SchemaColumn>[
              SchemaColumn(
                id: 'column-1',
                physicalName: 'Id',
                logicalType: 'integer',
                nullable: false,
              ),
            ],
          ),
        ],
        columns: const <SchemaColumn>[],
        keys: const <SchemaKey>[],
        revision: 4,
        fingerprint: 'schema-fingerprint-4',
        visibility: SchemaVisibility.authorizedSubset,
      );
      final privacy = SourcePrivacyStamp(
        generation: generation,
        label: SourcePrivacyLabel.internal,
        policyRevision: 1,
        labelRevision: 1,
        purposeId: 'preview',
        audienceId: 'analyst',
        evidenceId: 'privacy-evidence-1',
      );
      final scopes = <RequiredScope>[
        RequiredScope(
          schemaVersion: 1,
          resource: const SecurityResource(kind: 'source', id: 'source-1'),
          operations: const <String>['catalog.read'],
        ),
        RequiredScope(
          schemaVersion: 1,
          resource: const SecurityResource(kind: 'database', id: 'database-1'),
          operations: const <String>['catalog.read'],
        ),
        RequiredScope(
          schemaVersion: 1,
          resource: const SecurityResource(kind: 'table', id: 'table-1'),
          operations: const <String>['preview.read'],
        ),
      ];
      final grants = <PermissionGrantSnapshot>[
        for (var index = 0; index < scopes.length; index++)
          PermissionGrantSnapshot(
            ref: PermissionGrantRef('preview-provider-grant-$index'),
            session: session,
            generation: generation,
            principalId: 'principal-1',
            roleId: 'role-1',
            scope: scopes[index],
            policyRevision: 1,
            grantRevision: 1,
            checkedAt: now,
            expiresAt: now.add(const Duration(seconds: 15)),
          ),
      ];
      final authority = CurrentQueryAuthority(
        session: session,
        generation: generation,
        schema: schema,
        grants: grants,
        privacy: privacy,
      );
      final resolver = CurrentQueryAuthorityResolver(
        resolveGeneration: (session, context) async =>
            EngineResult<SourceGenerationStamp>.success(generation),
        resolveSchema: (
          session,
          generation,
          databaseId,
          tableIds,
          context,
        ) async => EngineResult<SchemaSnapshot>.success(schema),
        authorization: _RegisteredPreviewAuthorization(grants),
        resolvePrivacy: (generation, context) async =>
            EngineResult<SourcePrivacyStamp>.success(privacy),
      );
      final previews = RegisteredCatalogPreviews(authorityResolver: resolver);
      final query = QueryPlan(
        sourceScopes: const <String>['source-1'],
        ast: RelationalQueryAst(
          schemaVersion: 2,
          fields: const <String, Object?>{
            'op': 'project',
            'input': <String, Object?>{'op': 'scan', 'tableId': 'table-1'},
            'columns': <String>['column-1'],
          },
        ),
        parameterValues: const <QueryParameter>[],
        projection: const <String>['column-1'],
        filters: const <QueryPredicate>[],
        aggregates: const <QueryAggregate>[],
        order: const <QuerySort>[],
        limit: 2,
        securityScope: const SecurityScope(
          principalId: 'principal-1',
          roleId: 'role-1',
        ),
        revision: 3,
      );
      final issued = await previews.issueCatalogPreview(
        canonicalPlan: query,
        session: session,
        generation: generation,
        databaseId: 'database-1',
        tableId: 'table-1',
        projection: const <String>['column-1'],
        page: const PageRequest(limit: 2),
        authority: authority,
        context: context,
      );
      expect(issued, isA<EngineSuccess<AuthorizedPlan>>());
      final plan = (issued as EngineSuccess<AuthorizedPlan>).value;
      final binder = ProviderExecuteFrameBinder(
        resolveBinding: previews.resolveProviderBinding,
      );
      final result = await binder.resolveFrame(
        session,
        plan,
        const PageRequest(limit: 2),
        context,
      );
      expect(result, isA<EngineSuccess<ContractPayload>>());
      final frame = (result as EngineSuccess<ContractPayload>).value.fields;
      final payload = frame['payload']! as Map<String, Object?>;
      final grantsFrame = payload['grantScopes']! as List<Object?>;
      final operations =
          (grantsFrame.single! as Map<String, Object?>)['operations']
              as List<Object?>;
      expect(operations, <Object?>['preview.read']);
      expect(operations, isNot(contains('query.read')));
    },
  );
}

final class _RegisteredPreviewAuthorization
    implements PermissionAuthorizationPort {
  const _RegisteredPreviewAuthorization(this.grants);
  final List<PermissionGrantSnapshot> grants;

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async => const EngineResult<PermissionGrantRef>.failure(
    EngineFailure(
      code: 'test.unexpected_authorize',
      message: 'Expected exact preview grant refs.',
    ),
  );

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    for (final snapshot in grants) {
      if (snapshot.ref.value == grant.value) {
        return EngineResult<PermissionGrantSnapshot>.success(snapshot);
      }
    }
    return const EngineResult<PermissionGrantSnapshot>.failure(
      EngineFailure(
        code: 'test.grant_missing',
        message: 'Current grant not found.',
      ),
    );
  }
}

final class _NoAuthorization implements PermissionAuthorizationPort {
  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope required,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'test.denied', message: 'No authority.'),
  );

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'test.denied', message: 'No authority.'),
  );
}
