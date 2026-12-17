import 'package:dashboard_platform_foundation/platform_foundation.dart';
import 'package:test/test.dart';

void main() {
  test('native adapter forwards to its protected storage driver', () async {
    final driver = _MemoryNativeDriver();
    final store = NativeSecureSecretStore(driver);

    await store.write('vault-key', 'encoded-secret');
    expect(await store.read('vault-key'), 'encoded-secret');
    await store.delete('vault-key');

    expect(driver.values, isEmpty);
  });

  test('native factory refuses a missing OS secure-store driver', () {
    expect(() => createSecureSecretStore(), throwsA(isA<StateError>()));
  });

  test(
    'browser backend rejects persistent credential reads and writes',
    () async {
      const store = BrowserSecureSecretStore();

      await expectLater(
        store.write('key', 'credential'),
        throwsA(isA<BrowserCredentialStorageUnavailable>()),
      );
      await expectLater(
        store.read('key'),
        throwsA(isA<BrowserCredentialStorageUnavailable>()),
      );
    },
  );
}

final class _MemoryNativeDriver implements NativeSecureStorageDriver {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> writeProtected(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<String?> readProtected(String key) async => values[key];

  @override
  Future<void> deleteProtected(String key) async {
    values.remove(key);
  }
}
