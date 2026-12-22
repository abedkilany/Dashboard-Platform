import 'package:material_ui/material_ui.dart';

/// A presentation-only diagnostic supplied by the transformation feature.
final class MEditorDiagnosticView {
  const MEditorDiagnosticView({
    required this.code,
    required this.message,
    required this.line,
    required this.column,
  });

  final String code;
  final String message;
  final int line;
  final int column;
}

/// M editor shell. Parsing and execution stay in the injected feature layer.
class MEditorPanel extends StatefulWidget {
  const MEditorPanel({
    required this.initialText,
    required this.onChanged,
    this.diagnostics = const [],
    this.isReadOnly = false,
    super.key,
  });

  final String initialText;
  final ValueChanged<String> onChanged;
  final List<MEditorDiagnosticView> diagnostics;
  final bool isReadOnly;

  @override
  State<MEditorPanel> createState() => _MEditorPanelState();
}

class _MEditorPanelState extends State<MEditorPanel> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );

  @override
  void didUpdateWidget(covariant MEditorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialText != widget.initialText &&
        widget.initialText != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.initialText,
        selection: TextSelection.collapsed(offset: widget.initialText.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _controller,
        readOnly: widget.isReadOnly,
        minLines: 8,
        maxLines: 20,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.multiline,
        decoration: const InputDecoration(
          labelText: 'M transformation query',
          alignLabelWithHint: true,
          border: OutlineInputBorder(),
        ),
        onChanged: widget.onChanged,
      ),
      if (widget.diagnostics.isNotEmpty) ...[
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final diagnostic in widget.diagnostics)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.error_outline),
                  title: Text(diagnostic.message),
                  subtitle: Text(
                    '${diagnostic.code} · line ${diagnostic.line}, column ${diagnostic.column}',
                  ),
                ),
            ],
          ),
        ),
      ],
    ],
  );
}
