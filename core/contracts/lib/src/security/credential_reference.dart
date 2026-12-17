/// Opaque vault key safe to persist; never contains credential material.
final class CredentialReference {
  const CredentialReference({required this.id, required this.providerId});
  final String id;
  final String providerId;
}

/// Short-lived credential bytes. Callers must clear owned buffers after use.
final class SecretMaterial {
  SecretMaterial(List<int> bytes) : _bytes = List<int>.unmodifiable(bytes);
  final List<int> _bytes;
  List<int> exposeForVault() => List<int>.of(_bytes);
  @override
  String toString() => 'SecretMaterial([REDACTED])';
}
