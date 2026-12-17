import '../security/credential_reference.dart';

import 'connection_parameter_value.dart';
import '../security/credential_reference.dart';

/// Persistable connection metadata. Credentials are referenced by opaque ID only.
final class ConnectionProfile {
  ConnectionProfile({
    required this.id,
    required this.name,
    required this.providerId,
    required this.endpoint,
    required this.credential,
    required Map<String, ConnectionParameterValue?> parameters,
    required this.revision,
  }) : parameters = Map.unmodifiable(parameters);

  final String id;
  final String name;
  final String providerId;
  final Uri endpoint;
  final CredentialReference? credential;
  /// Null values are explicit and distinct from an omitted optional parameter.
  final Map<String, ConnectionParameterValue?> parameters;
  final int revision;
}
