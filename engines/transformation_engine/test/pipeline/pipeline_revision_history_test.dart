// Authored Part A source tests; NOT RUN.
import 'package:dashboard_transformation_engine/src/pipeline/pipeline_revision_history.dart';
import 'package:test/test.dart';

void main() {
  group('PipelineRevisionHistory', () {
    test('keeps ordered immutable revisions and supports undo/redo', () {
      final initial = PipelineRevisionHistory<String>.empty();
      final edited = initial.replaceSteps(
        expectedRevision: 0,
        steps: ['select_columns', 'filter_rows'],
      );

      expect(edited.isSuccess, isTrue);
      expect(initial.steps, isEmpty);
      expect(edited.history.steps, ['select_columns', 'filter_rows']);
      expect(edited.history.revision, 1);

      final undone = edited.history.undo(expectedRevision: 1);
      expect(undone.isSuccess, isTrue);
      expect(undone.history.steps, isEmpty);
      expect(undone.history.revision, 2);

      final redone = undone.history.redo(expectedRevision: 2);
      expect(redone.history.steps, ['select_columns', 'filter_rows']);
      expect(redone.history.revision, 3);
    });

    test('rejects a stale optimistic revision without changing state', () {
      final initial = PipelineRevisionHistory<String>.empty();
      final result = initial.replaceSteps(
        expectedRevision: 7,
        steps: ['rename_columns'],
      );

      expect(result.isSuccess, isFalse);
      expect(result.errorCode, 'plan.revisionConflict');
      expect(identical(result.history, initial), isTrue);
      expect(result.history.steps, isEmpty);
    });

    test('validation failure leaves the prior ordered plan intact', () {
      final initial = PipelineRevisionHistory<String>.empty();
      final result = initial.replaceSteps(
        expectedRevision: 0,
        steps: ['step-1', 'step-1'],
        validate: (steps) => steps.toSet().length == steps.length,
      );

      expect(result.isSuccess, isFalse);
      expect(result.errorCode, 'plan.invalidSteps');
      expect(result.history.revision, 0);
      expect(result.history.steps, isEmpty);
    });

    test('a new edit after undo discards the abandoned redo branch', () {
      final first = PipelineRevisionHistory<String>.empty()
          .replaceSteps(expectedRevision: 0, steps: ['step-a'])
          .history;
      final second = first
          .replaceSteps(expectedRevision: 1, steps: ['step-a', 'step-b'])
          .history;
      final undone = second.undo(expectedRevision: 2).history;
      final fork = undone
          .replaceSteps(expectedRevision: 3, steps: ['step-a', 'step-c'])
          .history;

      expect(fork.steps, ['step-a', 'step-c']);
      expect(fork.canRedo, isFalse);
      expect(fork.snapshots, <List<String>>[
        <String>[],
        <String>['step-a'],
        <String>['step-a', 'step-c'],
      ]);
    });
  });
}
