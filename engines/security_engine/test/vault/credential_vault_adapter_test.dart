import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_security_engine/src/vault/credential_vault_adapter.dart';
import 'package:dashboard_security_engine/src/vault/secure_secret_store.dart';
import 'package:test/test.dart';

void main() {
  group('CredentialVaultAdapter', () {
    late _MemorySecureSecretStore store;
    late _MemoryCredentialRevocationHandler revocationHandler;
    late CredentialVaultAdapter vault;

    setUp(() {
      store = _MemorySecureSecretStore();
      revocationHandler = _MemoryCredentialRevocationHandler();
      vault = CredentialVaultAdapter(
        store: store,
        providerId: 'provider.test',
        revocationHandler: revocationHandler,
      );
    });

    test(
      'stores only an opaque reference and reads the original bytes',
      () async {
        final secretBytes = <int>[0, 1, 127, 255];
        final secret = SecretMaterial(secretBytes);
        final reference = await vault.put('profile-1', secret, _context());

        expect(secret.isDisposed, isTrue);
        expect(reference.providerId, 'provider.test');
        expect(reference.id, isNotEmpty);
        expect(store.values.values.single, isNot(contains('profile-1')));
        expect(store.values.values.single, isNot(contains('REDACTED')));
        final readBack = await vault.read(reference, _context());
        expect(readBack?.exposeForVault(), secretBytes);
        expect(readBack.toString(), 'SecretMaterial([REDACTED])');
      },
    );

    test(
      'delete removes the credential and a second read returns null',
      () async {
        final reference = await vault.put(
          'profile-1',
          SecretMaterial([1, 2, 3]),
          _context(),
        );

        await vault.delete(reference, _context());

        expect(store.values, isEmpty);
        expect(await vault.read(reference, _context()), isNull);
        expect(revocationHandler.invalidated, [reference]);
      },
    );

    test('rejects a reference scoped to another provider', () async {
      const foreignReference = CredentialReference(
        id: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        providerId: 'provider.other',
      );

      await expectLater(
        vault.delete(foreignReference, _context()),
        throwsA(isA<CredentialVaultInputException>()),
      );
      expect(store.values, isEmpty);
    });

    test('rejects empty profile identifiers before writing', () async {
      await expectLater(
        vault.put('  ', SecretMaterial([1]), _context()),
        throwsA(isA<CredentialVaultInputException>()),
      );
      expect(store.values, isEmpty);
    });

    test('does not write when the operation was cancelled', () async {
      final cancellation = CancellationToken()..cancel();
      final secret = SecretMaterial([1]);
      await expectLater(
        vault.put(
          'profile-1',
          secret,
          OperationContext(
            correlationId: 'test-correlation',
            cancellation: cancellation,
            deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
          ),
        ),
        throwsA(isA<OperationCancelled>()),
      );
      expect(store.values, isEmpty);
      expect(secret.isDisposed, isTrue);
    });

    test('maps backend failures to a redacted safe error', () async {
      store.failReads = true;
      const reference = CredentialReference(
        id: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        providerId: 'provider.test',
      );

      await expectLater(
        vault.read(reference, _context()),
        throwsA(
          isA<CredentialVaultStorageException>().having(
            (error) => error.correlationId,
            'correlationId',
            'corr-1',
          ),
        ),
      );
    });
  });
}

OperationContext _context() => OperationContext(
  correlationId: 'corr-1',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
);

final class _MemorySecureSecretStore implements SecureSecretStore {
  final Map<String, String> values = <String, String>{};
  bool failReads = false;

  @override
  Future<void> write(String key, String encodedSecret) async {
    values[key] = encodedSecret;
  }

  @override
  Future<String?> read(String key) async {
    if (failReads) throw StateError('private backend detail');
    return values[key];
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

final class _MemoryCredentialRevocationHandler
    implements CredentialRevocationHandler {
  final List<CredentialReference> invalidated = <CredentialReference>[];

  @override
  Future<void> invalidate(
    CredentialReference reference,
    OperationContext context,
  ) async {
    context.checkActive();
    invalidated.add(reference);
  }
}
