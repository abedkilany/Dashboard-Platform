import 'package:dashboard_platform_foundation/src/flutter_secure_storage_driver.dart';
import 'package:test/test.dart';

void main() {
  test('driver forwards key writes, reads and deletes', () async {
    final operations = _MemorySecureStorageOperations();
    final driver = FlutterSecureStorageDriver(operations: operations);

    await driver.writeProtected('vault.key', 'base64-secret');
    expect(await driver.readProtected('vault.key'), 'base64-secret');
    await driver.deleteProtected('vault.key');

    expect(operations.values, isEmpty);
    expect(operations.calls, [
      'write:vault.key',
      'read:vault.key',
      'delete:vault.key',
    ]);
  });
}

final class _MemorySecureStorageOperations implements SecureStorageOperations {
  final Map<String, String> values = <String, String>{};
  final List<String> calls = <String>[];

  @override
  Future<void> write({required String key, required String value}) async {
    calls.add('write:$key');
    values[key] = value;
  }

  @override
  Future<String?> read({required String key}) async {
    calls.add('read:$key');
    return values[key];
  }

  @override
  Future<void> delete({required String key}) async {
    calls.add('delete:$key');
    values.remove(key);
  }
}
