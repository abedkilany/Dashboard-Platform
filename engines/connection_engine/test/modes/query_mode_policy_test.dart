import 'package:dashboard_connection_engine/src/modes/query_mode_policy.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:test/test.dart';

void main() {
  const policy = QueryModePolicy();
  ModeRequest request({
    QueryExecutionMode mode = QueryExecutionMode.directQuery,
    bool grant = true,
    bool generation = true,
    bool privacy = true,
    int sources = 1,
    bool readOnly = true,
  }) => ModeRequest(
    mode: mode,
    readOnly: readOnly,
    grantActive: grant,
    generationCurrent: generation,
    privacyApproved: privacy,
    sourceCount: sources,
  );

  test('denies import/direct query with expired grant or stale generation', () {
    for (final mode in [
      QueryExecutionMode.import,
      QueryExecutionMode.directQuery,
    ]) {
      expect(
        () => policy.validate(request(mode: mode, grant: false)),
        throwsA(isA<ModeDenied>()),
      );
      expect(
        () => policy.validate(request(mode: mode, generation: false)),
        throwsA(isA<ModeDenied>()),
      );
    }
  });

  test('composite requires explicit privacy approval and multiple sources', () {
    expect(
      () => policy.validate(
        request(mode: QueryExecutionMode.composite, sources: 2, privacy: false),
      ),
      throwsA(isA<ModeDenied>()),
    );
    expect(
      () => policy.validate(
        request(mode: QueryExecutionMode.composite, sources: 1),
      ),
      throwsA(isA<ModeDenied>()),
    );
    expect(
      () => policy.validate(
        request(mode: QueryExecutionMode.composite, sources: 2),
      ),
      throwsA(isA<ModeDenied>()),
    );
  });

  test(
    'S02 single-source mode re-resolves exact current table grants',
    () async {
      final generation = SourceGenerationStamp(
        projectId: 'p1',
        profileId: 'profile',
        incarnationId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        profileRevision: 1,
        sourceId: 's1',
      );
      final ref = PermissionGrantRef('opaque_grant_reference_002');
      final session = const SessionRef('opaque_session_reference_002');
      final now = DateTime.now().toUtc();
      final port = _CurrentGrantPort(
        PermissionGrantSnapshot(
          ref: ref,
          session: session,
          generation: generation,
          principalId: 'u1',
          roleId: 'analyst',
          scope: RequiredScope(
            schemaVersion: 1,
            resource: const SecurityResource(kind: 'table', id: 't1'),
            operations: const ['query.read'],
          ),
          policyRevision: 2,
          grantRevision: 3,
          checkedAt: now,
          expiresAt: now.add(const Duration(seconds: 20)),
        ),
      );
      final context = OperationContext(
        correlationId: 'q1',
        cancellation: CancellationToken(),
        deadline: now.add(const Duration(minutes: 1)),
        projectId: 'p1',
        principalId: 'u1',
        roleId: 'analyst',
        sourceScope: const ['s1'],
      );
      await policy.validateAuthorized(
        mode: QueryExecutionMode.directQuery,
        session: session,
        tableScopes: [
          RequiredScope(
            schemaVersion: 1,
            resource: const SecurityResource(kind: 'table', id: 't1'),
            operations: const ['query.read'],
          ),
        ],
        grants: [ref],
        authorization: port,
        context: context,
      );
      expect(port.calls, 1);
    },
  );

  test(
    'S02 composite denies until an authoritative privacy lookup exists',
    () async {
      final context = OperationContext(
        correlationId: 'q2',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
        projectId: 'p1',
        principalId: 'u1',
        sourceScope: const ['s1', 's2'],
      );
      await expectLater(
        policy.validateAuthorized(
          mode: QueryExecutionMode.composite,
          session: const SessionRef('opaque_session_reference_003'),
          tableScopes: const [],
          grants: const [],
          authorization: _CurrentGrantPort(null),
          context: context,
        ),
        throwsA(isA<ModeDenied>()),
      );
    },
  );

  test(
    'composite resolves per-source grants before privacy approval',
    () async {
      final now = DateTime.now().toUtc();
      final s1 = _compositeSource('s1', 'one', now, import: true);
      final s2 = _compositeSource('s2', 'two', now);
      final authority = _CompositeGrantPort([s1, s2]);
      final context = _compositeContext(now);
      final privacyAuthority = _CompositePrivacyAuthority([s1, s2]);

      await policy.validateCompositeAuthorized(
        sources: <String, CompositeSourceGrantSet>{
          's1': s1.request,
          's2': s2.request,
        },
        privacyEvidence: <SourcePrivacyStamp>[s1.privacy, s2.privacy],
        authorization: authority,
        privacyPolicy: SourcePrivacyPolicy(privacyAuthority),
        context: context,
      );

      expect(authority.scopesSeen, <List<String>>[
        <String>['s1'],
        <String>['s2'],
      ]);
      expect(privacyAuthority.authorizedSources, <String>['s1', 's2']);
    },
  );

  test(
    'composite denies a stale source grant before materialization',
    () async {
      final now = DateTime.now().toUtc();
      final s1 = _compositeSource('s1', 'one', now);
      final s2 = _compositeSource('s2', 'two', now);
      final authority = _CompositeGrantPort([s1, s2], revokeSource: 's2');
      final privacyAuthority = _CompositePrivacyAuthority([s1, s2]);

      await expectLater(
        policy.validateCompositeAuthorized(
          sources: <String, CompositeSourceGrantSet>{
            's1': s1.request,
            's2': s2.request,
          },
          privacyEvidence: <SourcePrivacyStamp>[s1.privacy, s2.privacy],
          authorization: authority,
          privacyPolicy: SourcePrivacyPolicy(privacyAuthority),
          context: _compositeContext(now),
        ),
        throwsA(isA<ModeDenied>()),
      );

      expect(privacyAuthority.authorizedSources, isEmpty);
    },
  );

  test(
    'composite rechecks grants after privacy materialization approval',
    () async {
      final now = DateTime.now().toUtc();
      final s1 = _compositeSource('s1', 'one', now);
      final s2 = _compositeSource('s2', 'two', now);
      final authority = _CompositeGrantPort([s1, s2]);
      final privacyAuthority = _CompositePrivacyAuthority([s1, s2])
        ..onAuthorize = () => authority.revoked = 's2';

      await expectLater(
        policy.validateCompositeAuthorized(
          sources: <String, CompositeSourceGrantSet>{
            's1': s1.request,
            's2': s2.request,
          },
          privacyEvidence: <SourcePrivacyStamp>[s1.privacy, s2.privacy],
          authorization: authority,
          privacyPolicy: SourcePrivacyPolicy(privacyAuthority),
          context: _compositeContext(now),
        ),
        throwsA(isA<ModeDenied>()),
      );
    },
  );
}

final class _CompositePrivacyAuthority implements SourcePrivacyAuthority {
  _CompositePrivacyAuthority(List<_CompositeSource> sources)
    : _stamps = <String, SourcePrivacyStamp>{
        for (final source in sources) source.request.sourceId: source.privacy,
      };

  final Map<String, SourcePrivacyStamp> _stamps;
  final List<String> authorizedSources = <String>[];
  void Function()? onAuthorize;

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async => _stamps[generation.sourceId];

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async {
    authorizedSources.add(stamp.generation.sourceId!);
    onAuthorize?.call();
    return SourcePrivacyAuthorization(
      state: SourcePrivacyAuthorizationState.granted,
      evidenceId: stamp.evidenceId,
      policyRevision: stamp.policyRevision,
    );
  }
}

OperationContext _compositeContext(DateTime now) => OperationContext(
  correlationId: 'composite-request',
  cancellation: CancellationToken(),
  deadline: now.add(const Duration(minutes: 1)),
  projectId: 'p1',
  principalId: 'u1',
  roleId: 'analyst',
  sourceScope: const <String>['s1', 's2'],
  modelRevision: 3,
);

_CompositeSource _compositeSource(
  String sourceId,
  String suffix,
  DateTime now, {
  bool import = false,
}) {
  final generation = SourceGenerationStamp(
    projectId: 'p1',
    profileId: 'profile-$suffix',
    incarnationId: suffix.padRight(32, 'a'),
    profileRevision: 1,
    sourceId: sourceId,
  );
  final session = SessionRef('composite-session-$suffix');
  final ref = PermissionGrantRef('composite-grant-reference-$suffix');
  final scope = RequiredScope(
    schemaVersion: 2,
    resource: SecurityResource(kind: 'table', id: 'table-$suffix'),
    operations: <String>[import ? 'import.read' : 'query.read'],
  );
  return _CompositeSource(
    request: CompositeSourceGrantSet(
      sourceId: sourceId,
      mode: import ? QueryExecutionMode.import : QueryExecutionMode.directQuery,
      session: session,
      generation: generation,
      tableScopes: <RequiredScope>[scope],
      grants: <PermissionGrantRef>[ref],
    ),
    snapshot: PermissionGrantSnapshot(
      ref: ref,
      session: session,
      generation: generation,
      principalId: 'u1',
      roleId: 'analyst',
      scope: scope,
      policyRevision: 1,
      grantRevision: 1,
      checkedAt: now,
      expiresAt: now.add(const Duration(seconds: 20)),
    ),
    privacy: SourcePrivacyStamp(
      generation: generation,
      label: SourcePrivacyLabel.internal,
      policyRevision: 1,
      labelRevision: 1,
      purposeId: 'dashboard',
      audienceId: 'analyst',
      evidenceId: 'privacy-$suffix',
    ),
  );
}

final class _CompositeSource {
  const _CompositeSource({
    required this.request,
    required this.snapshot,
    required this.privacy,
  });
  final CompositeSourceGrantSet request;
  final PermissionGrantSnapshot snapshot;
  final SourcePrivacyStamp privacy;
}

final class _CompositeGrantPort implements PermissionAuthorizationPort {
  _CompositeGrantPort(List<_CompositeSource> sources, {this.revokeSource})
    : _snapshots = <String, PermissionGrantSnapshot>{
        for (final source in sources)
          source.snapshot.ref.value: source.snapshot,
      };

  final Map<String, PermissionGrantSnapshot> _snapshots;
  final String? revokeSource;
  String? revoked;
  final List<List<String>> scopesSeen = <List<String>>[];

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'unused', message: 'unused'),
  );

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    scopesSeen.add(List<String>.of(context.sourceScope));
    final current = _snapshots[grant.value];
    if (current == null ||
        current.generation.sourceId == revokeSource ||
        current.generation.sourceId == revoked) {
      return const EngineResult.failure(
        EngineFailure(code: 'revoked', message: 'revoked'),
      );
    }
    return EngineResult.success(current);
  }
}

final class _CurrentGrantPort implements PermissionAuthorizationPort {
  _CurrentGrantPort(this.snapshot);
  final PermissionGrantSnapshot? snapshot;
  int calls = 0;

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'unused', message: 'unused'),
  );

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    calls++;
    final value = snapshot;
    if (value == null) {
      return const EngineResult.failure(
        EngineFailure(code: 'missing', message: 'missing'),
      );
    }
    return EngineResult.success(value);
  }
}
