import 'package:test/test.dart';

import '../lib/src/mariadb_profile_policy.dart';

void main() {
  test('accepts verified TLS and bounded read-only parameters by default', () {
    expect(
      () => MariaDbProfilePolicy.validate(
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
      () => MariaDbProfilePolicy.validate(readOnly: true, tlsEnabled: false),
      throwsA(isA<InvalidMariaDbProfile>()),
    );
    expect(
      () => MariaDbProfilePolicy.validate(
        readOnly: true,
        validateCertificateChain: false,
      ),
      throwsA(isA<InvalidMariaDbProfile>()),
    );
    expect(
      () => MariaDbProfilePolicy.validate(
        readOnly: true,
        validateHostname: false,
      ),
      throwsA(isA<InvalidMariaDbProfile>()),
    );
    expect(
      () => MariaDbProfilePolicy.validate(
        readOnly: true,
        trustAnyCertificate: true,
      ),
      throwsA(isA<InvalidMariaDbProfile>()),
    );
    expect(
      () => MariaDbProfilePolicy.validate(
        readOnly: true,
        allowTlsDowngrade: true,
      ),
      throwsA(isA<InvalidMariaDbProfile>()),
    );
    expect(
      () => MariaDbProfilePolicy.validate(readOnly: false),
      throwsA(isA<InvalidMariaDbProfile>()),
    );
  });

  test(
    'reports MariaDB identity only when product and version are explicit',
    () {
      expect(
        MariaDbProfilePolicy.serverIdentity(
          product: 'MariaDB',
          version: '11.4',
        ),
        isNotNull,
      );
      expect(
        MariaDbProfilePolicy.serverIdentity(product: null, version: '11.4'),
        isNull,
      );
      expect(
        MariaDbProfilePolicy.serverIdentity(product: 'MySQL', version: '8.4'),
        isNull,
      );
      expect(
        MariaDbProfilePolicy.serverIdentity(product: 'MariaDB', version: null),
        isNull,
      );
    },
  );
}
