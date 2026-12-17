import 'package:dashboard_security_engine/dashboard_security_engine.dart';

/// Web deliberately has no persistent database credential store.
///
/// Browser database access must use the authenticated gateway. Gateway
/// session credentials belong in a separate, short-lived in-memory session
/// implementation and must never be passed to this durable vault port.
final class BrowserSecureSecretStore implements SecureSecretStore {
  const BrowserSecureSecretStore();

  @override
  Future<void> write(String key, String encodedSecret) =>
      Future<void>.error(const BrowserCredentialStorageUnavailable());

  @override
  Future<String?> read(String key) =>
      Future<String?>.error(const BrowserCredentialStorageUnavailable());

  @override
  Future<void> delete(String key) =>
      Future<void>.error(const BrowserCredentialStorageUnavailable());
}

final class BrowserCredentialStorageUnavailable implements Exception {
  const BrowserCredentialStorageUnavailable();
  @override
  String toString() => 'Persistent database credentials are unavailable on Web';
}
