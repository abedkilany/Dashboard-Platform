import 'package:dashboard_connector_web_api/web_api.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  const generation = SourceGenerationStamp(
    projectId: 'project',
    profileId: 'profile',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: 'source',
  );
  OperationContext context() => OperationContext(
    correlationId: 'test',
    cancellation: CancellationToken(),
    deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    projectId: 'project',
    principalId: 'user',
    roleId: 'role',
    sourceScope: const ['source'],
  );
  const credential = CredentialReference(id: 'reference', providerId: 'api');

  test('denies cleartext targets before reading credentials', () async {
    final vault = _Vault();
    final transport = HttpsBearerApiTransport(
      vault: vault,
      validateAuthority: (_, _, _, _) async => true,
    );
    await expectLater(
      transport.sendGet(
        uri: Uri.parse('http://example.org'),
        credential: credential,
        generation: generation,
        maxResponseBytes: 1024,
        context: context(),
      ),
      throwsA(isA<ApiExecutionException>()),
    );
    expect(vault.reads, 0);
  });

  test('denies missing current authority before reading credentials', () async {
    final vault = _Vault();
    final transport = HttpsBearerApiTransport(
      vault: vault,
      validateAuthority: (_, _, _, _) async => false,
    );
    await expectLater(
      transport.sendGet(
        uri: Uri.parse('https://example.org'),
        credential: credential,
        generation: generation,
        maxResponseBytes: 1024,
        context: context(),
      ),
      throwsA(isA<ApiExecutionException>()),
    );
    expect(vault.reads, 0);
  });
}

final class _Vault implements CredentialVaultPort {
  int reads = 0;
  @override
  Future<SecretMaterial?> read(
    CredentialReference reference,
    OperationContext context,
  ) async {
    reads++;
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
