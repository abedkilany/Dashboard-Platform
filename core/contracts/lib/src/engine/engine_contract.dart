import '../operation/operation_context.dart';

enum EngineId {
  connection,
  discovery,
  permission,
  security,
  query,
  cache,
  diagnostics,
  transformation,
  relationship,
  visualization,
  kpi,
  calculation,
  dashboard,
  filter,
  storage,
  refresh,
  performance,
  mapping,
  export,
  localization,
  update,
}

enum EngineCapability {
  read,
  writeProject,
  executeQuery,
  export,
  platformSecureStorage,
}

/// Common lifecycle and capability boundary implemented by each engine facade.
abstract interface class EngineContract {
  EngineId get id;
  Set<EngineCapability> get capabilities;
  Future<void> initialize(OperationContext context);
  Future<void> dispose();
}

/// Typed success/failure envelope; empty success is still an explicit value.
sealed class EngineResult<T> {
  const EngineResult();
  const factory EngineResult.success(T value) = EngineSuccess<T>;
  const factory EngineResult.failure(EngineFailure failure) = EngineFailed<T>;
}

final class EngineSuccess<T> extends EngineResult<T> {
  const EngineSuccess(this.value);
  final T value;
}

final class EngineFailed<T> extends EngineResult<T> {
  const EngineFailed(this.failure);
  final EngineFailure failure;
}

final class EngineFailure {
  const EngineFailure({
    required this.code,
    required this.message,
    this.retryable = false,
  });
  final String code;
  final String message;
  final bool retryable;
}
