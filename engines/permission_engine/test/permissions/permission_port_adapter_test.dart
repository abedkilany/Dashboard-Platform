import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/permission_scope_policy.dart';
import 'permission_adapter_test_support.dart';
import 'permission_storage_test_support.dart';

void main() {
  final scope = RequiredScope(
    schemaVersion: 1,
    resource: SecurityResource(kind: 'source', id: 'source-1'),
    operations: <String>['catalog.read'],
  );

  test('checks persisted scope and invalidates changed grants', () async {
    final harness = await PermissionAdapterHarness.create(scope: scope);
    harness.connector.observed = permissionTestGrants(PermissionState.granted);
    final first = await harness.adapter.evaluate(
      const SessionRef('session-1'),
      scope,
      permissionTestContext(),
    );
    final granted = (first as EngineSuccess<PermissionReport>).value;
    expect(permissionReportAuthorizes(granted), isTrue);
    expect(granted.revision, 1);

    harness.connector.observed = permissionTestGrants(PermissionState.denied);
    final second = await harness.adapter.evaluate(
      const SessionRef('session-1'),
      scope,
      permissionTestContext(),
    );
    final denied = (second as EngineSuccess<PermissionReport>).value;
    expect(denied.revision, 2);
    expect(permissionReportAuthorizes(denied), isFalse);
    expect(harness.invalidator.calls.single.previousRevision, 1);
    expect(harness.invalidator.calls.single.currentRevision, 2);
  });

  test('missing policy blocks provider query', () async {
    final harness = await PermissionAdapterHarness.create(
      scope: scope,
      savePolicy: false,
    );
    harness.connector.observed = permissionTestGrants(PermissionState.granted);
    final result = await harness.adapter.evaluate(
      const SessionRef('session-1'),
      scope,
      permissionTestContext(),
    );
    expect(result, isA<EngineFailed<PermissionReport>>());
    expect(harness.connector.grantCalls, 0);
  });

  test('profile revision change during provider I/O fails closed', () async {
    final harness = await PermissionAdapterHarness.create(scope: scope);
    harness.connector.observed = permissionTestGrants(PermissionState.granted);
    harness.connector.afterGrant = () => harness.profiles.items['profile-1'] =
        permissionTestProfile(revision: 2);
    final result = await harness.adapter.evaluate(
      const SessionRef('session-1'),
      scope,
      permissionTestContext(),
    );
    expect(result, isA<EngineFailed<PermissionReport>>());
    expect(
      (result as EngineFailed<PermissionReport>).failure.code,
      'permission.generation_changed_during_check',
    );
  });

  test(
    'failed invalidation is retried before releasing the changed report',
    () async {
      final harness = await PermissionAdapterHarness.create(scope: scope);
      harness.invalidator.failNext = true;
      harness.connector.observed = permissionTestGrants(
        PermissionState.granted,
      );
      await harness.adapter.evaluate(
        const SessionRef('session-1'),
        scope,
        permissionTestContext(),
      );
      harness.connector.observed = permissionTestGrants(
        PermissionState.unknown,
      );
      final failed = await harness.adapter.evaluate(
        const SessionRef('session-1'),
        scope,
        permissionTestContext(),
      );
      expect(failed, isA<EngineFailed<PermissionReport>>());
      final retried = await harness.adapter.evaluate(
        const SessionRef('session-1'),
        scope,
        permissionTestContext(),
      );
      expect((retried as EngineSuccess<PermissionReport>).value.revision, 2);
      expect(harness.invalidator.calls, hasLength(2));
    },
  );

  test(
    'concurrent evaluations serialize evidence revisions for one scoped key',
    () async {
      final harness = await PermissionAdapterHarness.create(scope: scope);
      final enteredProvider = Completer<void>();
      final releaseProvider = Completer<void>();
      var firstCall = true;
      harness.connector.beforeGrant = () async {
        if (!firstCall) return;
        firstCall = false;
        enteredProvider.complete();
        await releaseProvider.future;
      };
      harness.connector.observed = permissionTestGrants(
        PermissionState.granted,
      );
      final first = harness.adapter.evaluate(
        const SessionRef('session-1'),
        scope,
        permissionTestContext(),
      );
      await enteredProvider.future;

      harness.connector.observed = permissionTestGrants(PermissionState.denied);
      final second = harness.adapter.evaluate(
        const SessionRef('session-1'),
        scope,
        permissionTestContext(),
      );
      releaseProvider.complete();

      await first;
      final latest = (await second as EngineSuccess<PermissionReport>).value;
      expect(latest.revision, 2);
      expect(latest.required.single.state, PermissionState.denied);
      expect(harness.invalidator.calls.single.currentRevision, 2);
    },
  );
}
