import 'package:dashboard_contracts/dashboard_contracts.dart';

const String sqlServerCredentialProviderId = 'sql_server';
const String sqlServerAuthModeParameter = 'authMode';
const String sqlServerUserParameter = 'username';

enum SqlServerAuthenticationMode { sqlPassword, windowsIntegrated }

final class SqlServerAuthCapability {
  const SqlServerAuthCapability({
    required this.modes,
    required this.windowsIntegratedAvailable,
  });

  final Set<SqlServerAuthenticationMode> modes;
  final bool windowsIntegratedAvailable;
}

final class SqlServerAuthIdentityScope {
  const SqlServerAuthIdentityScope({
    required this.kind,
    required this.principal,
  });

  final String kind;
  final String? principal;
}

sealed class SqlServerAuthDecision {
  const SqlServerAuthDecision();
}

final class SqlServerAuthAllowed extends SqlServerAuthDecision {
  const SqlServerAuthAllowed(this.mode);
  final SqlServerAuthenticationMode mode;
}

final class SqlServerAuthDenied extends SqlServerAuthDecision {
  const SqlServerAuthDenied(this.code);
  final String code;
}

/// Validates auth mode and vault-reference scope without handling secret bytes.
final class SqlServerAuthenticationPolicy {
  const SqlServerAuthenticationPolicy();

  SqlServerAuthDecision validate(
    ConnectionProfile profile,
    SqlServerAuthCapability capability, {
    required bool requireSavedCredential,
  }) {
    if (profile.providerId != sqlServerCredentialProviderId) {
      return const SqlServerAuthDenied('provider_mismatch');
    }
    final value = profile.parameters[sqlServerAuthModeParameter];
    if (value is! TextParameterValue) {
      return const SqlServerAuthDenied('auth_mode_missing');
    }
    final mode = switch (value.value) {
      'sqlPassword' => SqlServerAuthenticationMode.sqlPassword,
      'windowsIntegrated' => SqlServerAuthenticationMode.windowsIntegrated,
      _ => null,
    };
    if (mode == null || !capability.modes.contains(mode)) {
      return const SqlServerAuthDenied('auth_mode_unsupported');
    }
    if (mode == SqlServerAuthenticationMode.sqlPassword) {
      final username = profile.parameters[sqlServerUserParameter];
      if (username is! TextParameterValue ||
          username.value.trim().isEmpty ||
          username.value.length > 256) {
        return const SqlServerAuthDenied('username_required');
      }
      final reference = profile.credential;
      if (requireSavedCredential && reference == null) {
        return const SqlServerAuthDenied('credential_reference_required');
      }
      if (reference != null &&
          (reference.providerId != profile.providerId ||
              reference.id.isEmpty)) {
        return const SqlServerAuthDenied('credential_reference_mismatch');
      }
    }
    if (mode == SqlServerAuthenticationMode.windowsIntegrated &&
        (!capability.windowsIntegratedAvailable ||
            profile.credential != null)) {
      return const SqlServerAuthDenied('integrated_auth_unavailable');
    }
    return SqlServerAuthAllowed(mode);
  }
}
