import '../operation/operation_context.dart';
import 'engine_contract.dart';
import 'engine_port_types.dart';

/// Trusted local transformation engine; resolved inputs are supplied by the
/// composition/query boundary, never by an untrusted UI production path.
/// Outputs remain raw local computation until D03 authorizes derived lineage.
abstract interface class StructuredTransformationPort {
  Future<EngineResult<TransformValidation>> validateStructured(
    TransformPlan plan,
    Map<String, SchemaSnapshot> declaredInputSchemas,
    OperationContext context,
  );

  Stream<EngineResult<QueryBatch>> evaluateStructured(
    TransformPlan plan,
    Map<String, QueryBatch> declaredInputs,
    OperationContext context,
  );
}

/// Project metadata only: no cached rows, credentials or provider sessions.
final class StoredTransformPipeline {
  const StoredTransformPipeline({
    required this.projectId,
    required this.pipelineId,
    required this.plan,
    required this.projectRevision,
    this.mSource,
  });

  final ProjectId projectId;
  final String pipelineId;
  final TransformPlan plan;
  final int projectRevision;

  /// Original editable M source when this pipeline was authored in M.
  ///
  /// Null identifies legacy or structured-only pipelines. Source text is
  /// metadata; credentials and source rows are never stored here.
  final String? mSource;

  /// Stable immutable plan identity used by D03 result lineage. It derives
  /// from the persisted pipeline key and revision, not a caller digest.
  TransformPlanIdentity get identity => TransformPlanIdentity(
    pipelineId: pipelineId,
    revision: plan.revision,
    schemaVersion: plan.schemaVersion,
  );
}

/// Adapter implemented with the existing StoragePort and atomic ProjectWrite
/// CAS. The V2 persisted grammar is validated before load/save/replay.
abstract interface class TransformPipelineRepositoryPort {
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  );

  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  );
}

/// Atomic persistence for an editable M document and its compiled plan.
///
/// Implementations must save both values in the same project revision CAS.
/// Keeping this as a subtype preserves existing structured-only repositories.
abstract interface class MSourcePipelineRepositoryPort
    implements TransformPipelineRepositoryPort {
  Future<EngineResult<StoredTransformPipeline>> saveMSourcePipeline(
    String pipelineId,
    TransformPlan plan,
    String mSource,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  );
}
