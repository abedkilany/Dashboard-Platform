import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/permission_authorization_adapter.dart';
import '../../lib/src/permission_policy_repository.dart';
import 'permission_adapter_test_support.dart';
import 'permission_storage_test_support.dart';

void main() {
  final scope = RequiredScope(
    schemaVersion: 1,
    resource: const SecurityResource(
      kind: 'table',
      id: 'sqlserver:v1:object:abc:db:schema:table',
    ),
    operations: const <String>['query.read'],
  );
  final validEvidence = PermissionEvidence(
    kind: 'grant:query.read',
    reference: 'sqlserver:8bb11f7ac8c7c66d278cfc2d7e6b3c7f9c7a1c22',
    observedAt: DateTime.utc(2026, 1, 1),
  );

  Future<
    ({
      PermissionAuthorizationAdapter adapter,
      PermissionTestConnector connector,
      PermissionTestInvalidator invalidator,
      PermissionPolicyRepository policies,
      PermissionTestProfiles profiles,
    })
  >
  harness({DateTime Function()? clock}) async {
    final profiles = PermissionTestProfiles()
      ..items['profile-1'] = permissionTestProfile();
    final connector = PermissionTestConnector();
    connector.observed = ObservedGrants(
      schemaVersion: 1,
      resource: scope.resource,
      operations: const <PermissionItem>[
        PermissionItem(operation: 'query.read', state: PermissionState.granted),
      ],
      evidence: <PermissionEvidence>[validEvidence],
    );
    final storage = PermissionTestStorage(document: permissionTestProject());
    final policies = PermissionPolicyRepository(storage, profiles);
    await policies.write(
      profileId: 'profile-1',
      generation: permissionTestGeneration(),
      scope: scope,
      expectedPolicyRevision: null,
      context: authContext(),
    );
    final invalidator = PermissionTestInvalidator();
    final adapter = PermissionAuthorizationAdapter(
      connector: connector,
      profiles: profiles,
      policies: policies,
      generationForSession: (session, context) async =>
          permissionTestGeneration(),
      identityForSession: (session, context) async =>
          const PermissionSessionIdentity(
            principalId: 'sql-login-1',
            roleId: 'analyst',
          ),
      invalidator: invalidator,
      clock: clock,
      newReference: () =>
          PermissionGrantRef('0123456789abcdefghij0123456789ab'),
    );
    return (
      adapter: adapter,
      connector: connector,
      invalidator: invalidator,
      policies: policies,
      profiles: profiles,
    );
  }

  test(
    'registers and resolves only a current provider-evidenced grant',
    () async {
      final h = await harness();
      final authorized = await h.adapter.authorizeRead(
        const SessionRef('session-1'),
        scope,
        authContext(),
      );
      final ref = (authorized as EngineSuccess<PermissionGrantRef>).value;
      final resolved = await h.adapter.resolveCurrentGrant(ref, authContext());

      expect(resolved, isA<EngineSuccess<PermissionGrantSnapshot>>());
      final snapshot =
          (resolved as EngineSuccess<PermissionGrantSnapshot>).value;
      expect(snapshot.principalId, 'sql-login-1');
      expect(snapshot.roleId, 'analyst');
      expect(snapshot.policyRevision, 1);
      expect(snapshot.grantRevision, 1);
      expect(
        snapshot.expiresAt.difference(snapshot.checkedAt),
        const Duration(seconds: 30),
      );
    },
  );

  test(
    'unknown or missing exact-operation evidence never creates a grant',
    () async {
      final h = await harness();
      h.connector.observed = ObservedGrants(
        schemaVersion: 1,
        resource: scope.resource,
        operations: const <PermissionItem>[
          PermissionItem(
            operation: 'query.read',
            state: PermissionState.granted,
          ),
        ],
        evidence: const <PermissionEvidence>[],
      );

      final result = await h.adapter.authorizeRead(
        const SessionRef('session-1'),
        scope,
        authContext(),
      );

      expect(result, isA<EngineFailed<PermissionGrantRef>>());
    },
  );

  test('forged and cross-principal references are rejected', () async {
    final h = await harness();
    final forged = await h.adapter.resolveCurrentGrant(
      PermissionGrantRef('abcdefghij0123456789abcdefghij01'),
      authContext(),
    );
    expect(forged, isA<EngineFailed<PermissionGrantSnapshot>>());

    final authorized = await h.adapter.authorizeRead(
      const SessionRef('session-1'),
      scope,
      authContext(),
    );
    final ref = (authorized as EngineSuccess<PermissionGrantRef>).value;
    final otherPrincipal = await h.adapter.resolveCurrentGrant(
      ref,
      authContext(principalId: 'another-login'),
    );
    expect(otherPrincipal, isA<EngineFailed<PermissionGrantSnapshot>>());
  });

  test(
    'a context missing the source cannot issue or resolve a grant',
    () async {
      final h = await harness();
      const session = SessionRef('session-1');
      final outsideSource = authContext(sourceScope: const ['other-source']);
      final denied = await h.adapter.authorizeRead(
        session,
        scope,
        outsideSource,
      );
      expect(denied, isA<EngineFailed<PermissionGrantRef>>());
      expect(h.connector.grantCalls, 0);

      final authorized = await h.adapter.authorizeRead(
        session,
        scope,
        authContext(),
      );
      final ref = (authorized as EngineSuccess<PermissionGrantRef>).value;
      expect(
        await h.adapter.resolveCurrentGrant(ref, outsideSource),
        isA<EngineFailed<PermissionGrantSnapshot>>(),
      );
      expect(
        await h.adapter.resolveCurrentGrant(ref, authContext()),
        isA<EngineSuccess<PermissionGrantSnapshot>>(),
      );
    },
  );

  test(
    'grant evidence change revokes old ref and invalidates before new grant',
    () async {
      final h = await harness();
      final first = (await h.adapter.authorizeRead(
        const SessionRef('session-1'),
        scope,
        authContext(),
      ) as EngineSuccess<PermissionGrantRef>).value;
      h.connector.observed = ObservedGrants(
        schemaVersion: 1,
        resource: scope.resource,
        operations: const <PermissionItem>[
          PermissionItem(
            operation: 'query.read',
            state: PermissionState.granted,
          ),
        ],
        evidence: <PermissionEvidence>[
          PermissionEvidence(
            kind: 'grant:query.read',
            reference: 'sqlserver:different-current-evidence',
            observedAt: DateTime.utc(2026, 1, 2),
          ),
        ],
      );
      final oldGrant = await h.adapter.resolveCurrentGrant(
        first,
        authContext(),
      );

      expect(oldGrant, isA<EngineFailed<PermissionGrantSnapshot>>());
      expect(h.invalidator.calls, hasLength(1));
      expect(h.invalidator.calls.single.previousRevision, 1);
      expect(h.invalidator.calls.single.currentRevision, 2);
    },
  );

  test(
    'retries failed invalidation before issuing a grant for changed evidence',
    () async {
      final h = await harness();
      final first = (await h.adapter.authorizeRead(
        const SessionRef('session-1'),
        scope,
        authContext(),
      ) as EngineSuccess<PermissionGrantRef>).value;
      h.connector.observed = ObservedGrants(
        schemaVersion: 1,
        resource: scope.resource,
        operations: const <PermissionItem>[
          PermissionItem(
            operation: 'query.read',
            state: PermissionState.granted,
          ),
        ],
        evidence: <PermissionEvidence>[
          PermissionEvidence(
            kind: 'grant:query.read',
            reference: 'sqlserver:updated-current-evidence',
            observedAt: DateTime.utc(2026, 1, 2),
          ),
        ],
      );
      h.invalidator.failNext = true;

      final deniedDuringInvalidation = await h.adapter.authorizeRead(
        const SessionRef('session-1'),
        scope,
        authContext(),
      );

      expect(deniedDuringInvalidation, isA<EngineFailed<PermissionGrantRef>>());
      expect(
        (deniedDuringInvalidation as EngineFailed<PermissionGrantRef>)
            .failure
            .code,
        'permission.invalidation_pending',
      );
      expect(h.invalidator.calls, [(previousRevision: 1, currentRevision: 2)]);
      expect(
        await h.adapter.resolveCurrentGrant(first, authContext()),
        isA<EngineFailed<PermissionGrantSnapshot>>(),
      );

      final retried = await h.adapter.authorizeRead(
        const SessionRef('session-1'),
        scope,
        authContext(),
      );

      expect(retried, isA<EngineSuccess<PermissionGrantRef>>());
      final renewed = (retried as EngineSuccess<PermissionGrantRef>).value;
      expect(h.invalidator.calls, [
        (previousRevision: 1, currentRevision: 2),
        (previousRevision: 1, currentRevision: 2),
      ]);
      expect(
        (await h.adapter.resolveCurrentGrant(renewed, authContext())),
        isA<EngineSuccess<PermissionGrantSnapshot>>(),
      );
      expect(
        await h.adapter.resolveCurrentGrant(first, authContext()),
        isA<EngineFailed<PermissionGrantSnapshot>>(),
      );
    },
  );

  test('expired references fail after authoritative reread', () async {
    var now = DateTime.utc(2026, 1, 2);
    final h = await harness(clock: () => now);
    final ref = (await h.adapter.authorizeRead(
      const SessionRef('session-1'),
      scope,
      authContext(),
    ) as EngineSuccess<PermissionGrantRef>).value;
    now = now.add(const Duration(seconds: 31));

    final result = await h.adapter.resolveCurrentGrant(ref, authContext());

    expect(result, isA<EngineFailed<PermissionGrantSnapshot>>());
  });

  test(
    'profile replacement during provider I/O cannot register a grant',
    () async {
      final h = await harness();
      h.connector.afterGrant = () =>
          h.profiles.items['profile-1'] = permissionTestProfile(revision: 2);

      final result = await h.adapter.authorizeRead(
        const SessionRef('session-1'),
        scope,
        authContext(),
      );

      expect(result, isA<EngineFailed<PermissionGrantRef>>());
    },
  );

  test(
    'policy revision changed during provider I/O cannot register a grant',
    () async {
      final h = await harness();
      h.connector.beforeGrant = () async {
        await h.policies.write(
          profileId: 'profile-1',
          generation: permissionTestGeneration(),
          scope: scope,
          expectedPolicyRevision: 1,
          context: authContext(),
        );
      };

      final result = await h.adapter.authorizeRead(
        const SessionRef('session-1'),
        scope,
        authContext(),
      );

      expect(result, isA<EngineFailed<PermissionGrantRef>>());
    },
  );
}

OperationContext authContext({
  String principalId = 'sql-login-1',
  List<String> sourceScope = const ['source-1'],
}) => OperationContext(
  correlationId: 'permission-auth-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2099),
  projectId: 'project-1',
  principalId: principalId,
  roleId: 'analyst',
  sourceScope: sourceScope,
);
