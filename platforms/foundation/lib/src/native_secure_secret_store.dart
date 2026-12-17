import 'package:dashboard_security_engine/dashboard_security_engine.dart';

/// Narrow bridge implemented by each platform's OS key store integration.
///
/// Windows must bind this to Windows Credential Manager or an equivalent
/// protected secret service; macOS to Keychain; Linux to Secret Service or a
/// documented protected equivalent; iOS/Android to platform secure storage.
/// An implementation must reject access when the platform's secure facility
/// is unavailable and must not fall back to plaintext files or preferences.
abstract interface class NativeSecureStorageDriver {
  Future<void> writeProtected(String key, String value);
  Future<String?> readProtected(String key);
  Future<void> deleteProtected(String key);
}

/// Adapts an OS-backed driver to the security engine's vault backend port.
final class NativeSecureSecretStore implements SecureSecretStore {
  const NativeSecureSecretStore(this._driver);

  final NativeSecureStorageDriver _driver;

  @override
  Future<void> write(String key, String encodedSecret) =>
      _driver.writeProtected(key, encodedSecret);

  @override
  Future<String?> read(String key) => _driver.readProtected(key);

  @override
  Future<void> delete(String key) => _driver.deleteProtected(key);
}
