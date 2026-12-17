import 'package:dashboard_contracts/dashboard_contracts.dart';

void validateConnectionProfile({
  required String id,
  required String name,
  required String providerId,
  required Uri endpoint,
  String? database,
  required CredentialReference? credential,
  required Map<String, ConnectionParameterValue?> parameters,
}) {
  if (id.trim().isEmpty || name.trim().isEmpty || providerId.trim().isEmpty) {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Profile ID, name, and provider are required.',
    );
  }
  if (database != null && database.trim().isEmpty) {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Optional database names must be non-empty when present.',
    );
  }
  if (!endpoint.hasAuthority ||
      endpoint.host.isEmpty ||
      endpoint.userInfo.isNotEmpty) {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Profile endpoint is invalid or contains embedded credentials.',
    );
  }
  if (_hasSensitiveUriQuery(endpoint)) {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Profile endpoint must not contain secret query parameters.',
    );
  }
  if (credential != null &&
      (credential.id.trim().isEmpty || credential.providerId.trim().isEmpty)) {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Credential reference is incomplete.',
    );
  }
  for (final entry in parameters.entries) {
    if (entry.key.trim().isEmpty || _isSecretName(entry.key)) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Profile parameter name is invalid or secret-bearing.',
      );
    }
    final value = entry.value;
    if (value case DecimalParameterValue(:final value) when !value.isFinite) {
      throw const StorageException(
        StorageErrorCode.invalidDocument,
        'Decimal profile parameters must be finite.',
      );
    }
    if (value case UriParameterValue(:final value)) {
      if (value.userInfo.isNotEmpty || _hasSensitiveUriQuery(value)) {
        throw const StorageException(
          StorageErrorCode.invalidDocument,
          'URI profile parameters must not contain credentials or secret query parameters.',
        );
      }
    }
  }
}

void validateStoredProfileScope(ConnectionProfile profile, String projectId) {
  if (profile.projectId != projectId) {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Stored profile escaped its project scope.',
    );
  }
}

bool _hasSensitiveUriQuery(Uri uri) =>
    uri.queryParameters.keys.any(_isSecretName);

bool _isSecretName(String name) {
  final normalized = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  return normalized.contains('password') ||
      normalized.contains('passwd') ||
      normalized.contains('secret') ||
      normalized.contains('token') ||
      normalized.contains('apikey') ||
      normalized.contains('credential');
}
