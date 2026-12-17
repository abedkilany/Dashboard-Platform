/// Validates security-relevant PostgreSQL profile options before any adapter
/// can attempt a connection. This is a policy object, not a network provider.
final class RelationalProfilePolicy {
  const RelationalProfilePolicy._();

  static RelationalProfilePolicy validate({
    bool tlsEnabled = true,
    bool validateCertificateChain = true,
    bool validateHostname = true,
    bool trustAnyCertificate = false,
    bool allowTlsDowngrade = false,
    required bool readOnly,
    Map<String, Object?> providerParameters = const {},
  }) {
    if (!tlsEnabled || !validateCertificateChain || !validateHostname ||
        trustAnyCertificate || allowTlsDowngrade) {
      throw const InvalidRelationalProfile('tlsPolicy');
    }
    if (!readOnly) throw const InvalidRelationalProfile('readOnly');
    const allowed = <String>{'applicationName', 'connectTimeoutSeconds'};
    if (providerParameters.keys.any((key) => !allowed.contains(key))) {
      throw const InvalidRelationalProfile('unsupportedParameter');
    }
    final timeout = providerParameters['connectTimeoutSeconds'];
    if (timeout != null && (timeout is! int || timeout < 1 || timeout > 300)) {
      throw const InvalidRelationalProfile('connectTimeoutSeconds');
    }
    final appName = providerParameters['applicationName'];
    if (appName != null && (appName is! String || appName.isEmpty || appName.length > 64)) {
      throw const InvalidRelationalProfile('applicationName');
    }
    return const RelationalProfilePolicy._();
  }
}

final class InvalidRelationalProfile implements Exception {
  const InvalidRelationalProfile(this.code);
  final String code;
  @override
  String toString() => 'Invalid PostgreSQL profile: $code';
}
