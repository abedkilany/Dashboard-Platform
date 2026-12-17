import '../engine/engine_port_types.dart';
import 'cancellation_token.dart';

/// Request-scoped metadata and cooperative cancellation; contains no secrets.
final class OperationContext {
  const OperationContext({
    required this.correlationId,
    required this.cancellation,
    required this.deadline,
    this.projectId,
    String? requestId,
    this.principalId,
    this.roleId,
    this.sourceScope = const <String>[],
    this.budget,
    this.modelRevision,
  }) : requestId = requestId ?? correlationId;

  final String correlationId;
  final String requestId;
  final CancellationToken cancellation;
  final DateTime deadline;
  DateTime get deadlineUtc => deadline.toUtc();

  /// Project scope for project-owned records; null where no project is active.
  final String? projectId;
  final String? principalId;
  final String? roleId;

  /// Source scope is read-only by convention; callers should pass a const list.
  final List<String> sourceScope;
  final ExecutionBudget? budget;
  final int? modelRevision;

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
