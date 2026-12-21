import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/source_auth/sql_server_authentication_policy.dart';

void main() {
  group('AC-F110 SQL Server authentication policy', () {
    final policy = SqlServerAuthenticationPolicy();
    final capability = SqlServerAuthCapability(
      modes: const {
        SqlServerAuthenticationMode.sqlPassword,
        SqlServerAuthenticationMode.windowsIntegrated,
      },
      windowsIntegratedAvailable: true,
    );

    test('accepts SQL password mode only with scoped vault reference', () {
      final result = policy.validate(
        _profile(
          parameters: const {
            'authMode': TextParameterValue('sqlPassword'),
            'username': TextParameterValue('fixture-user'),
          },
          credential: const CredentialReference(
            id: 'vault-ref-fixture',
            providerId: 'sql_server',
          ),
        ),
        capability,
        requireSavedCredential: true,
      );
      expect(result, isA<SqlServerAuthAllowed>());
      expect(
        (result as SqlServerAuthAllowed).mode,
        SqlServerAuthenticationMode.sqlPassword,
      );
    });

    test('rejects a credential reference from another provider', () {
      final result = policy.validate(
        _profile(
          parameters: const {
            'authMode': TextParameterValue('sqlPassword'),
            'username': TextParameterValue('fixture-user'),
          },
          credential: const CredentialReference(
            id: 'vault-ref-fixture',
            providerId: 'postgresql',
          ),
        ),
        capability,
        requireSavedCredential: true,
      );
      expect(result, isA<SqlServerAuthDenied>());
      expect(
        (result as SqlServerAuthDenied).code,
        'credential_reference_mismatch',
      );
    });

    test('rejects integrated auth when the host lacks that capability', () {
      final result = policy.validate(
        _profile(
          parameters: const {
            'authMode': TextParameterValue('windowsIntegrated'),
          },
        ),
        const SqlServerAuthCapability(
          modes: {SqlServerAuthenticationMode.windowsIntegrated},
          windowsIntegratedAvailable: false,
        ),
        requireSavedCredential: false,
      );
      expect(result, isA<SqlServerAuthDenied>());
      expect(
        (result as SqlServerAuthDenied).code,
        'integrated_auth_unavailable',
      );
    });
  });
}

ConnectionProfile _profile({
  required Map<String, ConnectionParameterValue?> parameters,
  CredentialReference? credential,
}) => ConnectionProfile(
  id: 'fixture-profile',
  incarnationId: '0123456789abcdef0123456789abcdef',
  projectId: 'fixture-project',
  name: 'Fixture SQL Server',
  providerId: 'sql_server',
  endpoint: Uri.parse('sqlserver://localhost:1433'),
  credential: credential,
  parameters: parameters,
  revision: 1,
);
