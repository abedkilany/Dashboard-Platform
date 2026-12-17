import 'cancellation_token.dart';

/// Request-scoped metadata and cooperative cancellation; contains no secrets.
final class OperationContext {
  const OperationContext({
    required this.correlationId,
    required this.cancellation,
    required this.deadline,
  });

  final String correlationId;
  final CancellationToken cancellation;
  final DateTime deadline;

  bool get isExpired => DateTime.now().toUtc().isAfter(deadline.toUtc());

  void checkActive() {
    cancellation.throwIfCancelled();
    if (isExpired) throw const OperationDeadlineExceeded();
  }
}

final class OperationDeadlineExceeded implements Exception {
  const OperationDeadlineExceeded();
  @override
  String toString() => 'Operation deadline exceeded';
}
