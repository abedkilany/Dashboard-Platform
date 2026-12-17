import '../operation/operation_context.dart';
import '../security/credential_reference.dart';
import 'connection_parameter_value.dart';
import 'connection_profile.dart';

abstract interface class ConnectionProfilePort {
  /// All methods are scoped to `context.projectId`; implementations must fail
  /// closed when projectId is absent and never return another project's profile.
  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context,
  );
  Future<ConnectionProfile> replace(
    ConnectionProfile profile,
    int expectedRevision,
    OperationContext context,
  );

  /// Reads the authoritative persisted profile in the active project on every
  /// call. Implementations must not serve a cache here: null, malformed data,
  /// or an unknown incarnation must fail closed for reconnect/revoke decisions.
  Future<ConnectionProfile?> getById(String id, OperationContext context);
  Future<List<ConnectionProfile>> list(OperationContext context);
  Future<void> delete(
    String id,
    int expectedRevision,
    OperationContext context,
  );
}

final class ConnectionProfileDraft {
  const ConnectionProfileDraft({
    required this.id,
    required this.projectId,
    required this.name,
    required this.providerId,
    required this.endpoint,
    this.database,
    this.parameters = const {},
    this.credential,
  });
  final String id;
  final String projectId;
  final String name;
  final String providerId;
  final Uri endpoint;
  final String? database;
  final Map<String, ConnectionParameterValue?> parameters;

  /// Opaque vault reference only; never credential bytes.
  final CredentialReference? credential;

  ConnectionProfileDraft withCredential(CredentialReference reference) =>
      ConnectionProfileDraft(
        id: id,
        projectId: projectId,
        name: name,
        providerId: providerId,
        endpoint: endpoint,
        database: database,
        parameters: parameters,
        credential: reference,
      );
}
