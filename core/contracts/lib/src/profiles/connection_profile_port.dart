import '../operation/operation_context.dart';
import 'connection_parameter_value.dart';
import 'connection_profile.dart';

abstract interface class ConnectionProfilePort {
  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context,
  );
  Future<ConnectionProfile> replace(
    ConnectionProfile profile,
    int expectedRevision,
    OperationContext context,
  );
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
    required this.name,
    required this.providerId,
    required this.endpoint,
    this.parameters = const {},
  });
  final String id;
  final String name;
  final String providerId;
  final Uri endpoint;
  final Map<String, ConnectionParameterValue?> parameters;
}
