import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'native_secure_secret_store.dart';

/// Operations used by the plugin adapter; injectable for deterministic tests.
abstract interface class SecureStorageOperations {
  Future<void> write({required String key, required String value});
  Future<String?> read({required String key});
  Future<void> delete({required String key});
}

/// Native key-store driver backed by the pinned `flutter_secure_storage`
/// plugin. This file is imported only by the non-Web conditional factory.
final class FlutterSecureStorageDriver implements NativeSecureStorageDriver {
  const FlutterSecureStorageDriver({
    SecureStorageOperations operations = const _PluginSecureStorageOperations(),
  }) : _operations = operations;

  final SecureStorageOperations _operations;

  @override
  Future<void> writeProtected(String key, String value) =>
      _operations.write(key: key, value: value);

  @override
  Future<String?> readProtected(String key) => _operations.read(key: key);

  @override
  Future<void> deleteProtected(String key) => _operations.delete(key: key);
}

final class _PluginSecureStorageOperations implements SecureStorageOperations {
  const _PluginSecureStorageOperations();

  static const _storage = FlutterSecureStorage();

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}
