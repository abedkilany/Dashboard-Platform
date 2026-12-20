import 'package:test/test.dart';

import '../lib/src/mysql_profile_policy.dart';

void main() {
  test('accepts verified TLS and bounded read-only parameters by default', () {
    expect(
      () => MySqlProfilePolicy.validate(
        readOnly: true,
        providerParameters: const {
          'applicationName': 'dashboard',
          'connectTimeoutSeconds': 15,
        },
      ),
      returnsNormally,
    );
  });

  test('rejects TLS weakening and write mode', () {
    expect(
      () => MySqlProfilePolicy.validate(readOnly: true, tlsEnabled: false),
      throwsA(isA<InvalidMySqlProfile>()),
    );
    expect(
      () => MySqlProfilePolicy.validate(
        readOnly: true,
        validateCertificateChain: false,
      ),
      throwsA(isA<InvalidMySqlProfile>()),
    );
    expect(
      () =>
          MySqlProfilePolicy.validate(readOnly: true, validateHostname: false),
      throwsA(isA<InvalidMySqlProfile>()),
    );
    expect(
      () => MySqlProfilePolicy.validate(
        readOnly: true,
        trustAnyCertificate: true,
      ),
      throwsA(isA<InvalidMySqlProfile>()),
    );
    expect(
      () =>
          MySqlProfilePolicy.validate(readOnly: true, allowTlsDowngrade: true),
      throwsA(isA<InvalidMySqlProfile>()),
    );
    expect(
      () => MySqlProfilePolicy.validate(readOnly: false),
      throwsA(isA<InvalidMySqlProfile>()),
    );
  });

  test('rejects unapproved and invalid parameters', () {
    expect(
      () => MySqlProfilePolicy.validate(
        readOnly: true,
        providerParameters: const {'allowPublicKeyRetrieval': true},
      ),
      throwsA(isA<InvalidMySqlProfile>()),
    );
    expect(
      () => MySqlProfilePolicy.validate(
        readOnly: true,
        providerParameters: const {'connectTimeoutSeconds': 301},
      ),
      throwsA(isA<InvalidMySqlProfile>()),
    );
  });
}
