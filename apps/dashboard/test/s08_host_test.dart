import 'dart:io';

import 'package:dashboard_app/bootstrap/authenticated_w02_host.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:test/test.dart';

void main() {
  group('AuthenticatedW02Host', () {
    test('captures only a complete authenticated project context', () {
      final context = _context();
      final host = _host(() => context);

      expect(host.captureContext(), same(context));
    });

    test('fails closed when the authenticated identity is incomplete', () {
      final host = _host(() => _context(principalId: null));

      expect(host.captureContext, throwsStateError);
    });

    test(
      'rejects a visual binding without its authorized result resolver',
      () async {
        final host = _host(_context, visualId: 'visual-1');

        await expectLater(host.start(), throwsStateError);
      },
    );
  });
}

AuthenticatedW02Host _host(
  OperationContext Function() newContext, {
  String? visualId,
}) => AuthenticatedW02Host(
  storage: _UnusedStorage(),
  profiles: _UnusedProfiles(),
  vault: _UnusedVault(),
  authorizePrivacyWrite: (_, _) async => true,
  authorizeApiPolicyWrite: (_, _) async => true,
  authorizeVisualAccess: ({
    required operation,
    required visualId,
    required context,
  }) async => true,
  newContext: newContext,
  hostExecutablePath: 'provider-host.exe',
  appPrivateDataDirectory: Directory.systemTemp,
  profileId: null,
  visualId: visualId,
);

OperationContext _context({String? principalId = 'principal-1'}) =>
    OperationContext(
      correlationId: 'host-test',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 2)),
      projectId: 'project-1',
      principalId: principalId,
      roleId: 'role-1',
      sourceScope: const ['source-1'],
    );

final class _UnusedStorage implements StoragePort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _UnusedProfiles implements ConnectionProfilePort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _UnusedVault implements CredentialVaultPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
