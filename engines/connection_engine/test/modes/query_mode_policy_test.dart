import 'package:dashboard_connection_engine/src/modes/query_mode_policy.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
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
