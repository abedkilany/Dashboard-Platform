/// Feature-local editor state. This is not a persisted or engine wire contract.
enum AdvancedOperatorKind {
  splitColumn,
  combineColumns,
  replaceValue,
  group,
  nestedJoin,
  append,
  pivot,
  unpivot,
}

/// Presentation-only values returned by the advanced operator editor.
///
/// An adapter must map this view state to the architect-approved versioned
/// transformation payload before it can be saved or executed.
final class LocalAdvancedOperatorDraft {
  const LocalAdvancedOperatorDraft({
    required this.kind,
    required this.inputReferences,
    required this.columnIds,
    required this.textOptions,
    required this.selectedOptions,
    this.limit,
  });

  final AdvancedOperatorKind kind;
  final List<String> inputReferences;
  final List<String> columnIds;
  final List<String> textOptions;
  final List<String> selectedOptions;
  final int? limit;
}

/// A stable column choice supplied by a feature-local schema snapshot view.
final class TransformationColumnChoice {
  const TransformationColumnChoice({required this.id, required this.label});

  final String id;
  final String label;
}
