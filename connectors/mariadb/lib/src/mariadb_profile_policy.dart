/// Dependency-free MariaDB profile validation. This is policy only, not a driver.
final class MariaDbProfilePolicy {
  const MariaDbProfilePolicy._();

  static MariaDbProfilePolicy validate({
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
      throw const InvalidMariaDbProfile('tlsPolicy');
    }
    if (!readOnly) throw const InvalidMariaDbProfile('readOnly');
    const allowed = <String>{'applicationName', 'connectTimeoutSeconds'};
    if (providerParameters.keys.any((key) => !allowed.contains(key))) {
      throw const InvalidMariaDbProfile('unsupportedParameter');
    }
    final timeout = providerParameters['connectTimeoutSeconds'];
    if (timeout != null && (timeout is! int || timeout < 1 || timeout > 300)) {
      throw const InvalidMariaDbProfile('connectTimeoutSeconds');
    }
    final appName = providerParameters['applicationName'];
    if (appName != null && (appName is! String || appName.isEmpty || appName.length > 64)) {
      throw const InvalidMariaDbProfile('applicationName');
    }
    return const MariaDbProfilePolicy._();
  }

  /// Reports identity only from explicit server metadata; never infer MariaDB
  /// from a MySQL-compatible handshake or protocol implementation.
  static MariaDbServerIdentity? serverIdentity({
    required String? product,
    required String? version,
  }) {
    if (product == null || version == null || product.trim().isEmpty ||
        version.trim().isEmpty) {
      return null;
    }
    if (product.toLowerCase() != 'mariadb') return null;
    return MariaDbServerIdentity(product: 'MariaDB', version: version);
  }
}

final class MariaDbServerIdentity {
  const MariaDbServerIdentity({required this.product, required this.version});
  final String product;
  final String version;
}

final class InvalidMariaDbProfile implements Exception {
  const InvalidMariaDbProfile(this.code);
  final String code;
  @override
  String toString() => 'Invalid MariaDB profile: $code';
}
