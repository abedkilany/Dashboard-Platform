/// Opaque vault key safe to persist; never contains credential material.
final class CredentialReference {
  const CredentialReference({required this.id, required this.providerId});
  final String id;
  final String providerId;
}

/// Short-lived credential bytes. Callers must clear owned buffers after use.
final class SecretMaterial {
  SecretMaterial(List<int> bytes) : _bytes = List<int>.of(bytes);
  final List<int> _bytes;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// Returns an owned copy for a vault/provider boundary. The receiver must
  /// clear that copy after use; it must not be logged or persisted.
  List<int> exposeForVault() {
    if (_disposed) throw StateError('Secret material has been disposed.');
    return List<int>.of(_bytes);
  }

  /// Overwrites this object's owned byte buffer. The original constructor
  /// input belongs to the caller and must be cleared separately by that owner.
  void dispose() {
    if (_disposed) return;
    for (var index = 0; index < _bytes.length; index++) {
      _bytes[index] = 0;
    }
    _disposed = true;
  }

  @override
  String toString() => 'SecretMaterial([REDACTED])';
}
