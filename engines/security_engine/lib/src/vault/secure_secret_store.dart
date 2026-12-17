/// Minimal backend contract for an operating-system protected secret store.
///
/// Implementations must encrypt at rest using OS facilities and must never
/// write these values to project files, logs, process arguments, or browser
/// storage. Values passed to this interface are base64 encoded bytes.
abstract interface class SecureSecretStore {
  Future<void> write(String key, String encodedSecret);
  Future<String?> read(String key);
  Future<void> delete(String key);
}
