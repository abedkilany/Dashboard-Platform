/// Dependency-free MySQL profile validation. This is policy only, not a driver.
final class MySqlProfilePolicy {
  const MySqlProfilePolicy._();

  static MySqlProfilePolicy validate({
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
      throw const InvalidMySqlProfile('tlsPolicy');
    }
    if (!readOnly) throw const InvalidMySqlProfile('readOnly');
    const allowed = <String>{'applicationName', 'connectTimeoutSeconds'};
    if (providerParameters.keys.any((key) => !allowed.contains(key))) {
      throw const InvalidMySqlProfile('unsupportedParameter');
    }
    final timeout = providerParameters['connectTimeoutSeconds'];
    if (timeout != null && (timeout is! int || timeout < 1 || timeout > 300)) {
      throw const InvalidMySqlProfile('connectTimeoutSeconds');
    }
    final appName = providerParameters['applicationName'];
    if (appName != null && (appName is! String || appName.isEmpty || appName.length > 64)) {
      throw const InvalidMySqlProfile('applicationName');
    }
    return const MySqlProfilePolicy._();
  }
}

final class InvalidMySqlProfile implements Exception {
  const InvalidMySqlProfile(this.code);
  final String code;
  @override
  String toString() => 'Invalid MySQL profile: $code';
}
