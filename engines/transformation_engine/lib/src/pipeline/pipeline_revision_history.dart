/// Immutable editor history for ordered pipeline drafts.
///
/// This is deliberately an in-memory state helper. It is not a persistence
/// adapter and cannot satisfy save/reopen acceptance without the architect's
/// approved project-storage extension.
final class PipelineRevisionHistory<T> {
  PipelineRevisionHistory._({
    required this.revision,
    required List<List<T>> snapshots,
    required this.cursor,
  }) : snapshots = List.unmodifiable(
         snapshots.map((snapshot) => List<T>.unmodifiable(snapshot)),
       );

  factory PipelineRevisionHistory.empty() => PipelineRevisionHistory<T>._(
    revision: 0,
    snapshots: const [[]],
    cursor: 0,
  );

  final int revision;
  final List<List<T>> snapshots;
  final int cursor;

  List<T> get steps => snapshots[cursor];
  bool get canUndo => cursor > 0;
  bool get canRedo => cursor + 1 < snapshots.length;

  PipelineHistoryResult<T> replaceSteps({
    required int expectedRevision,
    required Iterable<T> steps,
    bool Function(List<T> steps)? validate,
  }) {
    if (expectedRevision != revision) {
      return PipelineHistoryResult.failure(
        this,
        'plan.revisionConflict',
        'Pipeline changed since this edit was opened.',
      );
    }
    final nextSteps = List<T>.unmodifiable(steps);
    if (validate != null && !validate(nextSteps)) {
      return PipelineHistoryResult.failure(
        this,
        'plan.invalidSteps',
        'Pipeline steps failed validation; no change was applied.',
      );
    }
    final snapshots = this.snapshots.take(cursor + 1).toList()
      ..add(nextSteps);
    return PipelineHistoryResult.success(
      PipelineRevisionHistory<T>._(
        revision: revision + 1,
        snapshots: snapshots,
        cursor: snapshots.length - 1,
      ),
    );
  }

  PipelineHistoryResult<T> undo({required int expectedRevision}) =>
      _move(expectedRevision: expectedRevision, cursor: cursor - 1);

  PipelineHistoryResult<T> redo({required int expectedRevision}) =>
      _move(expectedRevision: expectedRevision, cursor: cursor + 1);

  PipelineHistoryResult<T> _move({
    required int expectedRevision,
    required int cursor,
  }) {
    if (expectedRevision != revision) {
      return PipelineHistoryResult.failure(
        this,
        'plan.revisionConflict',
        'Pipeline changed since this edit was opened.',
      );
    }
    if (cursor < 0 || cursor >= snapshots.length) {
      return PipelineHistoryResult.failure(
        this,
        'plan.historyUnavailable',
        'No pipeline revision exists in that direction.',
      );
    }
    return PipelineHistoryResult.success(
      PipelineRevisionHistory<T>._(
        revision: revision + 1,
        snapshots: snapshots,
        cursor: cursor,
      ),
    );
  }
}

final class PipelineHistoryResult<T> {
  const PipelineHistoryResult._({
    required this.history,
    this.errorCode,
    this.message,
  });

  factory PipelineHistoryResult.success(PipelineRevisionHistory<T> history) =>
      PipelineHistoryResult<T>._(history: history);

  factory PipelineHistoryResult.failure(
    PipelineRevisionHistory<T> history,
    String errorCode,
    String message,
  ) => PipelineHistoryResult<T>._(
    history: history,
    errorCode: errorCode,
    message: message,
  );

  final PipelineRevisionHistory<T> history;
  final String? errorCode;
  final String? message;
  bool get isSuccess => errorCode == null;
}
