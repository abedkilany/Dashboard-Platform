import 'package:test/test.dart';

import '../lib/src/relational_profile_policy.dart';

void main() {
  test('defaults to verified TLS and accepts bounded read-only settings', () {
    expect(
      () => RelationalProfilePolicy.validate(
        readOnly: true,
        providerParameters: const {
          'applicationName': 'dashboard',
          'connectTimeoutSeconds': 20,
        },
      ),
      returnsNormally,
    );
  });

  test(
    'rejects missing TLS, invalid chain policy, trust-all and downgrade',
    () {
      expect(
        () =>
            RelationalProfilePolicy.validate(readOnly: true, tlsEnabled: false),
        throwsA(isA<InvalidRelationalProfile>()),
      );
      expect(
        () => RelationalProfilePolicy.validate(
          readOnly: true,
          validateCertificateChain: false,
        ),
        throwsA(isA<InvalidRelationalProfile>()),
      );
      expect(
        () => RelationalProfilePolicy.validate(
          readOnly: true,
          validateHostname: false,
        ),
        throwsA(isA<InvalidRelationalProfile>()),
      );
      expect(
        () => RelationalProfilePolicy.validate(
          readOnly: true,
          trustAnyCertificate: true,
        ),
        throwsA(isA<InvalidRelationalProfile>()),
      );
      expect(
        () => RelationalProfilePolicy.validate(
          readOnly: true,
          allowTlsDowngrade: true,
        ),
        throwsA(isA<InvalidRelationalProfile>()),
      );
    },
  );

  test('requires read-only and rejects unknown or out-of-range parameters', () {
    expect(
      () => RelationalProfilePolicy.validate(readOnly: false),
      throwsA(isA<InvalidRelationalProfile>()),
    );
    expect(
      () => RelationalProfilePolicy.validate(
        readOnly: true,
        providerParameters: const {'sslmode': 'disable'},
      ),
      throwsA(isA<InvalidRelationalProfile>()),
    );
    expect(
      () => RelationalProfilePolicy.validate(
        readOnly: true,
        providerParameters: const {'connectTimeoutSeconds': 301},
      ),
      throwsA(isA<InvalidRelationalProfile>()),
    );
  });
}
