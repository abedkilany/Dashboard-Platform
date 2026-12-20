import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/current_query_authority_resolver.dart';
import 'package:test/test.dart';

void main() {
  test(
    'resolves exact current schema, grants and privacy around schema I/O',
    () async {
      final f = _Fixture();
      final resolver = f.resolver();
      final result = await resolver.authorizeAndResolve(
        session: f.session,
        generation: f.generation,
        databaseId: 'database-1',
        tableIds: const ['table-1'],
        scopes: f.scopes,
        context: f.context,
      );
      expect(result, isA<EngineSuccess<CurrentQueryAuthority>>());
      final authority = (result as EngineSuccess<CurrentQueryAuthority>).value;
      expect(authority.schema.fingerprint, 'fingerprint-1');
      expect(authority.grants, hasLength(3));
      expect(f.schemaReads, 1);
      final authorizeCount = f.authorization.authorizeCount;
      final rebound = await resolver.authorizeAndResolve(
        session: f.session,
        generation: f.generation,
        databaseId: 'database-1',
        tableIds: const ['table-1'],
        scopes: f.scopes,
        context: f.context,
        expectedGrants: authority.grants,
      );
      expect(rebound, isA<EngineSuccess<CurrentQueryAuthority>>());
      expect(f.authorization.authorizeCount, authorizeCount);
    },
  );

  test('denies changed privacy evidence after schema resolution', () async {
    final f = _Fixture();
    f.privacyChangesOnSchema = true;
    final result = await f.resolver().authorizeAndResolve(
      session: f.session,
      generation: f.generation,
      databaseId: 'database-1',
      tableIds: const ['table-1'],
      scopes: f.scopes,
      context: f.context,
    );
    expect(result, isA<EngineFailed<CurrentQueryAuthority>>());
  });

  test('denies a broadened or incomplete schema subset', () async {
    final f = _Fixture()..broadenSchema = true;
    final result = await f.resolver().authorizeAndResolve(
      session: f.session,
      generation: f.generation,
      databaseId: 'database-1',
      tableIds: const ['table-1'],
      scopes: f.scopes,
      context: f.context,
    );
    expect(result, isA<EngineFailed<CurrentQueryAuthority>>());
  });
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
    correlationId: 'authority-check',
    cancellation: CancellationToken(),
    deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: 'role-1',
    sourceScope: const ['source-1'],
  );
  final scopes = <RequiredScope>[
    RequiredScope(
      schemaVersion: 1,
      resource: const SecurityResource(kind: 'source', id: 'source-1'),
      operations: const ['catalog.read'],
    ),
    RequiredScope(
      schemaVersion: 1,
      resource: const SecurityResource(kind: 'database', id: 'database-1'),
      operations: const ['catalog.read'],
    ),
    RequiredScope(
      schemaVersion: 1,
      resource: const SecurityResource(kind: 'table', id: 'table-1'),
      operations: const ['preview.read'],
    ),
  ];
  late final _Authorization authorization = _Authorization(this);
  int schemaReads = 0;
  bool privacyChangesOnSchema = false;
  bool broadenSchema = false;

  SourcePrivacyStamp get privacy => SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'preview',
    audienceId: 'analyst',
    evidenceId: privacyChangesOnSchema && schemaReads > 0
        ? 'revoked-evidence'
        : 'evidence-1',
  );

  CurrentQueryAuthorityResolver resolver() => CurrentQueryAuthorityResolver(
    resolveGeneration: (session, context) async =>
        EngineResult.success(generation),
    resolveSchema: (session, generation, databaseId, tableIds, context) async {
      schemaReads++;
      final returned = broadenSchema ? ['table-1', 'table-extra'] : tableIds;
      return EngineResult.success(
        SchemaSnapshot(
          sourceId: 'source-1',
          databaseId: databaseId,
          tables: returned
              .map(
                (id) =>
                    SchemaTable(id: id, physicalName: id, columns: const []),
              )
              .toList(),
          columns: const [],
          keys: const [],
          revision: 1,
          fingerprint: 'fingerprint-1',
          schemaVersion: 2,
          visibility: SchemaVisibility.authorizedSubset,
        ),
      );
    },
    authorization: authorization,
    resolvePrivacy: (generation, context) async =>
        EngineResult.success(privacy),
  );
}

final class _Authorization implements PermissionAuthorizationPort {
  _Authorization(this.fixture);
  final _Fixture fixture;
  int _next = 0;
  int authorizeCount = 0;
  final Map<String, RequiredScope> _scopes = {};
  final Map<String, PermissionGrantSnapshot> _snapshots = {};

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async {
    authorizeCount++;
    final ref = PermissionGrantRef('grant-reference-${_next++}');
    _scopes[ref.value] = scope;
    return EngineResult.success(ref);
  }

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    final prior = _snapshots[grant.value];
    if (prior != null) return EngineResult.success(prior);
    final now = DateTime.now().toUtc();
    final snapshot = PermissionGrantSnapshot(
      ref: grant,
      session: fixture.session,
      generation: fixture.generation,
      principalId: 'principal-1',
      roleId: 'role-1',
      scope: _scopes[grant.value]!,
      policyRevision: 1,
      grantRevision: 1,
      checkedAt: now,
      expiresAt: now.add(const Duration(seconds: 20)),
    );
    _snapshots[grant.value] = snapshot;
    return EngineResult.success(snapshot);
  }
}
