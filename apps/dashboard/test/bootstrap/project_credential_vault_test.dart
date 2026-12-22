import 'package:dashboard_app/bootstrap/sources/project_credential_vault.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:test/test.dart';

void main() {
  test('routes matching opaque IDs to separate provider vaults', () async {
    final sql = _RecordingVault(1);
    final postgres = _RecordingVault(2);
    final vault = ProjectCredentialVault(
      profiles: _Profiles(),
      providers: {'sql_server': sql, 'postgresql': postgres},
    );
    const sqlRef = CredentialReference(id: 'same', providerId: 'sql_server');
    const pgRef = CredentialReference(id: 'same', providerId: 'postgresql');
    final context = OperationContext(
      correlationId: 'vault-routing-test',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      projectId: 'project-1',
    );
    final created = await vault.putForProvider(
      'postgresql', 'new-profile', SecretMaterial([5]), context,
    );
    expect(created.providerId, 'postgresql');
    expect(postgres.writes, ['new-profile']);
    expect(sql.writes, isEmpty);
    final first = await vault.read(sqlRef, context);
    final second = await vault.read(pgRef, context);
    expect(first!.exposeForVault(), [1]);
    expect(second!.exposeForVault(), [2]);
    first.dispose();
    second.dispose();
    await vault.delete(pgRef, context);
    expect(sql.deleted, isEmpty);
    expect(postgres.deleted, ['same']);
    await expectLater(
      vault.read(
        const CredentialReference(id: 'same', providerId: 'unknown'),
        context,
      ),
      throwsA(isA<CredentialVaultInputException>()),
    );
  });
}

final class _Profiles implements ConnectionProfilePort {
  @override
  Future<ConnectionProfile?> getById(String id, OperationContext context) async =>
      null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _RecordingVault implements CredentialVaultPort {
  _RecordingVault(this.value);
  final int value;
  final deleted = <String>[];
  final writes = <String>[];

  @override
  Future<CredentialReference> put(
    String profileId, SecretMaterial secret, OperationContext context,
  ) async {
    writes.add(profileId);
    secret.dispose();
    return CredentialReference(id: 'same', providerId: 'postgresql');
  }

  @override
  Future<SecretMaterial?> read(
    CredentialReference reference, OperationContext context,
  ) async => SecretMaterial([value]);

  @override
  Future<void> delete(
    CredentialReference reference, OperationContext context,
  ) async {
    deleted.add(reference.id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
