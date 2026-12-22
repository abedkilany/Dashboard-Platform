import 'package:material_ui/material_ui.dart';

/// View model keeps presentation independent of engine-private operators.
final class PipelineStepRow {
  const PipelineStepRow({
    required this.id,
    required this.title,
    required this.description,
    this.hasError = false,
  });

  final String id;
  final String title;
  final String description;
  final bool hasError;
}

/// Ordered pipeline history surface; commands are committed by its owner.
class PipelineEditorPanel extends StatelessWidget {
  const PipelineEditorPanel({
    required this.steps,
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
    required this.onReorder,
    required this.onRemove,
    super.key,
  });

  final List<PipelineStepRow> steps;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final void Function(int oldIndex, int newIndex) onReorder;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    if (steps.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _historyActions(),
          const SizedBox(height: 16),
          const Center(child: Text('No transformation steps yet.')),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _historyActions(),
        Expanded(
          child: ReorderableListView.builder(
            itemCount: steps.length,
            onReorderItem: onReorder,
            itemBuilder: (context, index) {
              final step = steps[index];
              return ListTile(
                key: ValueKey(step.id),
                leading: CircleAvatar(child: Text('${index + 1}')),
                title: Text(step.title),
                subtitle: Text(step.description),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (step.hasError)
                      const Tooltip(
                        message: 'This step needs attention',
                        child: Icon(Icons.error_outline),
                      ),
                    IconButton(
                      tooltip: 'Remove step',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => onRemove(step.id),
                    ),
                    const Icon(Icons.drag_handle),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _historyActions() => Row(
    children: [
      IconButton(
        tooltip: 'Undo pipeline edit',
        onPressed: canUndo ? onUndo : null,
        icon: const Icon(Icons.undo),
      ),
      IconButton(
        tooltip: 'Redo pipeline edit',
        onPressed: canRedo ? onRedo : null,
        icon: const Icon(Icons.redo),
      ),
      const Spacer(),
      Text('${steps.length} steps'),
    ],
  );
}
