import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Feature-local state that binds the pipeline editor to the public,
/// production repository port. It never imports an engine implementation.
final class PipelineEditorSession {
  PipelineEditorSession({
    required this.repository,
    required this.context,
    required this.pipelineId,
    required TransformPlan initialPlan,
    this.maxHistoryEntries = 50,
  }) : _plan = _validatePlan(initialPlan),
       _snapshots = <List<TransformStep>>[
         List<TransformStep>.unmodifiable(initialPlan.steps),
       ] {
    if (pipelineId.isEmpty ||
        pipelineId.length > 256 ||
        pipelineId.contains('\u0000') ||
        maxHistoryEntries < 2 ||
        maxHistoryEntries > 512) {
      throw ArgumentError('Invalid transformation pipeline session.');
    }
  }

  final TransformPipelineRepositoryPort repository;
  final OperationContext context;
  final String pipelineId;
  final int maxHistoryEntries;

  TransformPlan _plan;
  List<List<TransformStep>> _snapshots;
  int _cursor = 0;
  int _editRevision = 0;
  int _savedProjectRevision = 0;
  int? _savedPipelineRevision;

  TransformPlan get plan => _plan;
  int get projectRevision => _savedProjectRevision;
  int? get savedPipelineRevision => _savedPipelineRevision;
  bool get canUndo => _cursor > 0;
  bool get canRedo => _cursor + 1 < _snapshots.length;

  Future<EngineResult<StoredTransformPipeline>> open() async {
    final loaded = await repository.loadPipeline(pipelineId, context);
    switch (loaded) {
      case EngineFailed<StoredTransformPipeline>():
        return loaded;
      case EngineSuccess<StoredTransformPipeline>(:final value):
        if (value.plan.schemaVersion != 2 ||
            value.pipelineId != pipelineId ||
            value.projectId != context.projectId) {
          return const EngineResult<StoredTransformPipeline>.failure(
            EngineFailure(
              code: 'pipeline.sessionIdentityMismatch',
              message: 'Saved transformation pipeline could not be opened.',
            ),
          );
        }
        _plan = value.plan;
        _snapshots = <List<TransformStep>>[
          List<TransformStep>.unmodifiable(value.plan.steps),
        ];
        _cursor = 0;
        _editRevision = 0;
        _savedProjectRevision = value.projectRevision;
        _savedPipelineRevision = value.plan.revision;
        return loaded;
    }
  }

  EngineResult<TransformPlan> replaceSteps({
    required int expectedRevision,
    required List<TransformStep> steps,
  }) {
    if (expectedRevision != _editRevision) {
      return _planFailure('pipeline.editRevisionConflict');
    }
    if (steps.length > maxTransformSteps ||
        steps.any((step) => !step.isStructured)) {
      return _planFailure('pipeline.invalidSteps');
    }
    try {
      final next = TransformPlan(
        schemaVersion: 2,
        revision: _draftPipelineRevision,
        declaredInputs: _plan.declaredInputs,
        steps: steps,
      );
      _appendSnapshot(steps);
      _plan = next;
      _editRevision++;
      return EngineResult<TransformPlan>.success(_plan);
    } on ArgumentError {
      return _planFailure('pipeline.invalidSteps');
    }
  }

  EngineResult<TransformPlan> undo({required int expectedRevision}) =>
      _move(expectedRevision: expectedRevision, offset: -1);

  EngineResult<TransformPlan> redo({required int expectedRevision}) =>
      _move(expectedRevision: expectedRevision, offset: 1);

  Future<EngineResult<StoredTransformPipeline>> save() async {
    final saved = await repository.savePipeline(
      pipelineId,
      _plan,
      _savedPipelineRevision,
      _savedProjectRevision,
      context,
    );
    switch (saved) {
      case EngineFailed<StoredTransformPipeline>():
        return saved;
      case EngineSuccess<StoredTransformPipeline>(:final value):
        if (value.plan.revision != _plan.revision ||
            value.pipelineId != pipelineId ||
            value.projectId != context.projectId) {
          return const EngineResult<StoredTransformPipeline>.failure(
            EngineFailure(
              code: 'pipeline.saveIdentityMismatch',
              message: 'Transformation pipeline save could not be verified.',
            ),
          );
        }
        _savedPipelineRevision = value.plan.revision;
        _savedProjectRevision = value.projectRevision;
        _editRevision = 0;
        return saved;
    }
  }

  EngineResult<TransformPlan> _move({
    required int expectedRevision,
    required int offset,
  }) {
    if (expectedRevision != _editRevision) {
      return _planFailure('pipeline.editRevisionConflict');
    }
    final nextCursor = _cursor + offset;
    if (nextCursor < 0 || nextCursor >= _snapshots.length) {
      return _planFailure('pipeline.historyUnavailable');
    }
    _cursor = nextCursor;
    _plan = TransformPlan(
      schemaVersion: 2,
      revision: _draftPipelineRevision,
      declaredInputs: _plan.declaredInputs,
      steps: _snapshots[_cursor],
    );
    _editRevision++;
    return EngineResult<TransformPlan>.success(_plan);
  }

  int get _draftPipelineRevision => _savedPipelineRevision == null
      ? _plan.revision
      : _savedPipelineRevision! + 1;

  void _appendSnapshot(List<TransformStep> steps) {
    final next = _snapshots.take(_cursor + 1).toList()
      ..add(List<TransformStep>.unmodifiable(steps));
    if (next.length > maxHistoryEntries) next.removeAt(0);
    _snapshots = List<List<TransformStep>>.unmodifiable(next);
    _cursor = _snapshots.length - 1;
  }

  static TransformPlan _validatePlan(TransformPlan plan) {
    if (plan.schemaVersion != 2 || plan.steps.length > maxTransformSteps) {
      throw ArgumentError('Pipeline editor requires a valid V2 plan.');
    }
    return plan;
  }

  static EngineFailed<TransformPlan> _planFailure(String code) =>
      EngineFailed<TransformPlan>(
        EngineFailure(
          code: code,
          message: 'Transformation pipeline edit could not be applied.',
        ),
      );
}
