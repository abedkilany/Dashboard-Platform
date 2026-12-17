import '../security/credential_reference.dart';
import 'connection_parameter_value.dart';

/// True when a store-issued incarnation is encoded as 128 bits of lowercase hex.
bool isValidProfileIncarnationId(String value) =>
    RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

/// Persistable connection metadata. Credentials are referenced by opaque ID only.
final class ConnectionProfile {
  ConnectionProfile({
    required this.id,
    required this.incarnationId,
    required this.projectId,
    required this.name,
    required this.providerId,
    required this.endpoint,
    this.database,
    required this.credential,
    required Map<String, ConnectionParameterValue?> parameters,
    required this.revision,
  }) : parameters = Map.unmodifiable(parameters);

  final String id;

  /// Store-issued immutable identity for this persisted lifetime of [id].
  /// Callers and imports must never choose or restore this value.
  final String incarnationId;

  /// Owning project. Profile names are unique within this scope.
  final String projectId;
  final String name;
  final String providerId;
  final Uri endpoint;
  final String? database;
  final CredentialReference? credential;

  /// Null values are explicit and distinct from an omitted optional parameter.
  final Map<String, ConnectionParameterValue?> parameters;
  Map<String, ConnectionParameterValue?> get options => parameters;
  final int revision;
}
