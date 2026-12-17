import '../security/credential_reference.dart';

/// Persistable connection metadata. Credentials are referenced by opaque ID only.
final class ConnectionProfile {
  const ConnectionProfile({
    required this.id,
    required this.name,
    required this.providerId,
    required this.endpoint,
    required this.credential,
    required this.parameters,
    required this.revision,
  });

  final String id;
  final String name;
  final String providerId;
  final Uri endpoint;
  final CredentialReference? credential;
  final Map<String, String> parameters;
  final int revision;
}
