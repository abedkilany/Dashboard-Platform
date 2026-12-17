import 'protocol_version.dart';

/// Transport-neutral envelope. Payload values must be bounded and secret-free.
final class WireRequest {
  const WireRequest({
    required this.version,
    required this.requestId,
    required this.operation,
    required this.payload,
  });
  final ProtocolVersion version;
  final String requestId;
  final String operation;
  final Map<String, Object?> payload;
}
