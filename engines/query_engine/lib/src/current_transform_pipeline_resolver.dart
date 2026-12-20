import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Resolves a transformation from the project repository immediately before
/// use. Callers must evaluate the returned stored plan, never a caller-owned
/// plan that merely claims the same pipeline identity.
final class RepositoryCurrentTransformPipelineResolver {
  const RepositoryCurrentTransformPipelineResolver({required this.repository});

  final TransformPipelineRepositoryPort repository;

  Future<EngineResult<StoredTransformPipeline>> resolve(
    String pipelineId, {
    required int expectedRevision,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      if (pipelineId.isEmpty ||
          pipelineId.length > 256 ||
          pipelineId.contains('\u0000') ||
          expectedRevision < 0 ||
          context.projectId == null ||
          context.projectId!.isEmpty) {
        return _denied('query.transform_identity_invalid');
      }
      final loaded = await repository.loadPipeline(pipelineId, context);
      context.checkActive();
      if (loaded is! EngineSuccess<StoredTransformPipeline>) {
        return _denied('query.transform_pipeline_unavailable');
      }
      final stored = loaded.value;
      if (stored.projectId != context.projectId ||
          stored.pipelineId != pipelineId ||
          stored.plan.schemaVersion != 2 ||
          stored.plan.revision != expectedRevision ||
          stored.identity.pipelineId != pipelineId ||
          stored.identity.revision != expectedRevision ||
          stored.identity.schemaVersion != 2) {
        return _denied('query.transform_pipeline_stale');
      }
      context.checkActive();
      return EngineResult<StoredTransformPipeline>.success(stored);
    } on OperationCancelled {
      return _denied('query.transform_pipeline_unavailable');
    } on OperationDeadlineExceeded {
      return _denied('query.transform_pipeline_unavailable');
    } on Object {
      return _denied('query.transform_pipeline_unavailable');
    }
  }

  static EngineFailed<StoredTransformPipeline> _denied(String code) =>
      EngineFailed<StoredTransformPipeline>(
        EngineFailure(
          code: code,
          message: 'Current transformation pipeline is unavailable.',
        ),
      );
}
