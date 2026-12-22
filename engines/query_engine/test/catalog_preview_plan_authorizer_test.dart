import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/catalog_preview_plan_authorizer.dart';
import 'package:dashboard_query_engine/src/current_query_authority_resolver.dart';
import 'package:test/test.dart';

void main() {
  test('issues canonical bounded preview with exact independent scopes', () async {
    final fixture = _Fixture();
    QueryPlan? issuedPlan;
    final authorizer = CatalogPreviewPlanAuthorizer(
      authorityResolver: fixture.resolver,
      issuePreview:
          ({
            required canonicalPlan,
            required session,
            required generation,
            required databaseId,
            required tableId,
            required projection,
            required page,
            required authority,
            required context,
          }) async {
            issuedPlan = canonicalPlan;
            expect(session, fixture.session);
            expect(generation, fixture.generation);
            expect(databaseId, 'database-1');
            expect(tableId, 'table-1');
            expect(projection, <String>['column-2']);
            expect(page.limit, 25);
            expect(authority.grants, hasLength(3));
            return EngineResult.success(
              AuthorizedPlan(schemaVersion: 2, fields: const {'ref': 'opaque'}),
            );
          },
    );

    final result = await authorizer.authorizeCatalogPreview(
      session: fixture.session,
      generation: fixture.generation,
      databaseId: 'database-1',
      tableId: 'table-1',
      projection: Projection(
        schemaVersion: 2,
        columns: const <String>['column-2'],
        schemaFingerprint: 'fingerprint-1',
      ),
      page: const PageRequest(limit: 25),
      context: fixture.context,
    );
    expect(result, isA<EngineSuccess<AuthorizedPlan>>());
    final plan = issuedPlan!;
    expect(plan.sourceScopes, <String>['source-1']);
    expect(plan.ast.schemaVersion, 2);
    expect(plan.ast.fields, containsPair('op', 'project'));
    expect(plan.ast.fields['input'], containsPair('tableId', 'table-1'));
    expect(plan.projection, <String>['column-2']);
    expect(plan.limit, 25);
    expect(plan.filters, isEmpty);
    expect(plan.aggregates, isEmpty);
    expect(plan.order, isEmpty);
    expect(plan.parameterValues, isEmpty);
    expect(plan.revision, 8);
    expect(
      fixture.authorization.scopes.map(
        (scope) =>
            '${scope.resource.kind}:${scope.resource.id}:${scope.operations.single}',
      ),
      <String>[
        'source:source-1:catalog.read',
        'database:database-1:catalog.read',
        'table:table-1:preview.read',
      ],
    );
  });

  test(
    'rejects cursor and unselected columns without issuing a preview',
    () async {
      final fixture = _Fixture();
      var issueCount = 0;
      final authorizer = CatalogPreviewPlanAuthorizer(
        authorityResolver: fixture.resolver,
        issuePreview:
            ({
              required canonicalPlan,
              required session,
              required generation,
              required databaseId,
              required tableId,
              required projection,
              required page,
              required authority,
              required context,
            }) async {
              issueCount++;
              return EngineResult.success(
                AuthorizedPlan(
                  schemaVersion: 2,
                  fields: const {'ref': 'opaque'},
                ),
              );
            },
      );
      final input = <String, Object?>{
        'session': fixture.session,
        'generation': fixture.generation,
        'databaseId': 'database-1',
        'tableId': 'table-1',
        'projection': Projection(
          schemaVersion: 2,
          columns: const ['column-2'],
          schemaFingerprint: 'fingerprint-1',
        ),
        'context': fixture.context,
      };
      final cursorResult = await authorizer.authorizeCatalogPreview(
        session: input['session']! as SessionRef,
        generation: input['generation']! as SourceGenerationStamp,
        databaseId: 'database-1',
        tableId: 'table-1',
        projection: input['projection']! as Projection,
        page: const PageRequest(limit: 25, cursor: 'caller-cursor'),
        context: fixture.context,
      );
      expect(cursorResult, isA<EngineFailed<AuthorizedPlan>>());
      final wrongColumn = await authorizer.authorizeCatalogPreview(
        session: fixture.session,
        generation: fixture.generation,
        databaseId: 'database-1',
        tableId: 'table-1',
        projection: Projection(
          schemaVersion: 2,
          columns: const <String>['not-in-schema'],
          schemaFingerprint: 'fingerprint-1',
        ),
        page: const PageRequest(limit: 25),
        context: fixture.context,
      );
      expect(wrongColumn, isA<EngineFailed<AuthorizedPlan>>());
      expect(issueCount, 0);
    },
  );

  test(
    'rejects unknown schema object kind without issuing a preview',
    () async {
      final fixture = _Fixture()..tableKind = SchemaObjectKind.unknown;
      var issueCount = 0;
      final authorizer = CatalogPreviewPlanAuthorizer(
        authorityResolver: fixture.resolver,
        issuePreview:
            ({
              required canonicalPlan,
              required session,
              required generation,
              required databaseId,
              required tableId,
              required projection,
              required page,
              required authority,
              required context,
            }) async {
              issueCount++;
              return EngineResult.success(
                AuthorizedPlan(
                  schemaVersion: 2,
                  fields: const {'ref': 'opaque'},
                ),
              );
            },
      );
      final result = await authorizer.authorizeCatalogPreview(
        session: fixture.session,
        generation: fixture.generation,
        databaseId: 'database-1',
        tableId: 'table-1',
        projection: Projection(
          schemaVersion: 2,
          columns: const <String>['column-2'],
          schemaFingerprint: 'fingerprint-1',
        ),
        page: const PageRequest(limit: 25),
        context: fixture.context,
      );
      expect(result, isA<EngineFailed<AuthorizedPlan>>());
      expect(issueCount, 0);
    },
  );
}

final class _Fixture {
  final session = const SessionRef('session-1');
  final generation = const SourceGenerationStamp(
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
    sourceScope: const <String>['source-1'],
    modelRevision: 8,
  );
  late final _Authorization authorization = _Authorization(this);
  SchemaObjectKind tableKind = SchemaObjectKind.table;
  late final CurrentQueryAuthorityResolver resolver =
      CurrentQueryAuthorityResolver(
        resolveGeneration: (session, context) async =>
            EngineResult.success(generation),
        resolveSchema:
            (session, generation, databaseId, tableIds, context) async =>
                EngineResult.success(
                  SchemaSnapshot(
                    schemaVersion: 2,
                    sourceId: 'source-1',
                    databaseId: databaseId,
                    tables: <SchemaTable>[
                      SchemaTable(
                        id: 'table-1',
                        physicalName: 'Orders',
                        objectKind: tableKind,
                        columns: const <SchemaColumn>[
                          SchemaColumn(
                            id: 'column-1',
                            physicalName: 'Id',
                            logicalType: 'integer',
                            nullable: false,
                          ),
                          SchemaColumn(
                            id: 'column-2',
                            physicalName: 'Total',
                            logicalType: 'decimal',
                            nullable: true,
                          ),
                        ],
                      ),
                    ],
                    columns: const <SchemaColumn>[],
                    keys: const <SchemaKey>[],
                    revision: 1,
                    fingerprint: 'fingerprint-1',
                    visibility: SchemaVisibility.authorizedSubset,
                  ),
                ),
        authorization: authorization,
        resolvePrivacy: (generation, context) async => EngineResult.success(
          SourcePrivacyStamp(
            generation: generation,
            label: SourcePrivacyLabel.internal,
            policyRevision: 1,
            labelRevision: 1,
            purposeId: 'preview',
            audienceId: 'analyst',
            evidenceId: 'privacy-evidence-1',
          ),
        ),
      );
}

final class _Authorization implements PermissionAuthorizationPort {
  _Authorization(this.fixture);
  final _Fixture fixture;
  final List<RequiredScope> scopes = <RequiredScope>[];
  final Map<String, RequiredScope> _byRef = <String, RequiredScope>{};
  final Map<String, PermissionGrantSnapshot> _snapshots =
      <String, PermissionGrantSnapshot>{};
  int _next = 0;

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async {
    scopes.add(scope);
    final reference = PermissionGrantRef('preview-grant-reference-${_next++}');
    _byRef[reference.value] = scope;
    return EngineResult.success(reference);
  }

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    final existing = _snapshots[grant.value];
    if (existing != null) return EngineResult.success(existing);
    final checkedAt = DateTime.now().toUtc();
    final snapshot = PermissionGrantSnapshot(
      ref: grant,
      session: fixture.session,
      generation: fixture.generation,
      principalId: 'principal-1',
      roleId: 'role-1',
      scope: _byRef[grant.value]!,
      policyRevision: 1,
      grantRevision: 1,
      checkedAt: checkedAt,
      expiresAt: checkedAt.add(const Duration(seconds: 20)),
    );
    _snapshots[grant.value] = snapshot;
    return EngineResult.success(snapshot);
  }
}
