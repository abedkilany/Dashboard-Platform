import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

typedef SavePermissionPolicy = Future<int> Function(
  RequiredScope scope,
  int? expectedPolicyRevision,
);

/// Option supplied by the architect-frozen operation catalog; the editor has
/// no free-text field for creating unapproved permissions.
final class PermissionOperationOption {
  const PermissionOperationOption({
    required this.operation,
    required this.label,
  });

  final String operation;
  final String label;
}

/// Scoped policy editor. The injected callback persists through the project
/// repository with profile-generation and optimistic-revision validation.
final class PermissionPolicyEditor extends StatefulWidget {
  const PermissionPolicyEditor({
    required this.resources,
    required this.operations,
    required this.onSave,
    this.initialPolicy,
    this.expectedPolicyRevision,
    super.key,
  });

  final List<SecurityResource> resources;
  final List<PermissionOperationOption> operations;
  final RequiredScope? initialPolicy;
  final int? expectedPolicyRevision;
  final SavePermissionPolicy onSave;

  @override
  State<PermissionPolicyEditor> createState() => _PermissionPolicyEditorState();
}

final class _PermissionPolicyEditorState extends State<PermissionPolicyEditor> {
  int _resourceIndex = -1;
  int _initialResourceIndex = -1;
  int? _expectedPolicyRevision;
  late Set<String> _selected;
  bool _saving = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    _resourceIndex = widget.resources.indexWhere(
      (resource) =>
          resource.kind == widget.initialPolicy?.resource.kind &&
          resource.id == widget.initialPolicy?.resource.id,
    );
    if (_resourceIndex < 0 &&
        widget.initialPolicy == null &&
        widget.resources.isNotEmpty) {
      _resourceIndex = 0;
    }
    _initialResourceIndex = _resourceIndex;
    _expectedPolicyRevision = widget.expectedPolicyRevision;
    _selected = widget.initialPolicy?.operations.toSet() ?? <String>{};
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.operations
        .where((option) => _isValidOperation(option.operation))
        .toList(growable: false);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Required source permissions',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Denied or unknown observations block use; this policy never grants source access.',
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              initialValue:
                  _resourceIndex >= 0 &&
                      _resourceIndex < widget.resources.length
                  ? _resourceIndex
                  : null,
              decoration: const InputDecoration(labelText: 'Resource scope'),
              items: widget.resources
                  .asMap()
                  .entries
                  .map(
                    (entry) => DropdownMenuItem(
                      value: entry.key,
                      child: Text('${entry.value.kind}: ${entry.value.id}'),
                    ),
                  )
                  .toList(growable: false),
              onChanged: _saving || widget.resources.isEmpty
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() {
                          _resourceIndex = value;
                          _expectedPolicyRevision =
                              value == _initialResourceIndex
                              ? widget.expectedPolicyRevision
                              : null;
                        });
                      }
                    },
            ),
            const SizedBox(height: 8),
            for (final option in options)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(option.label),
                subtitle: Text(option.operation),
                value: _selected.contains(option.operation),
                onChanged: _saving
                    ? null
                    : (checked) => setState(() {
                        if (checked ?? false) {
                          _selected.add(option.operation);
                        } else {
                          _selected.remove(option.operation);
                        }
                      }),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _canSave(options) ? _save : null,
              icon: _saving
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: const Text('Save required permissions'),
            ),
            if (_status != null) ...<Widget>[
              const SizedBox(height: 8),
              Semantics(liveRegion: true, child: Text(_status!)),
            ],
          ],
        ),
      ),
    );
  }

  bool _canSave(List<PermissionOperationOption> options) =>
      !_saving &&
      widget.resources.isNotEmpty &&
      _resourceIndex >= 0 &&
      _resourceIndex < widget.resources.length &&
      _selected.isNotEmpty &&
      _selected.every(
        (item) => options.any((option) => option.operation == item),
      );

  Future<void> _save() async {
    final operations = _selected.toList()..sort();
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      final revision = await widget.onSave(
        RequiredScope(
          schemaVersion: 1,
          resource: widget.resources[_resourceIndex],
          operations: operations,
        ),
        _expectedPolicyRevision,
      );
      if (mounted) {
        setState(() {
          _expectedPolicyRevision = revision;
          _status = 'Policy saved at revision $revision';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = 'Policy could not be saved. Reload and retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

bool _isValidOperation(String operation) =>
    RegExp(r'^[a-z][a-z0-9_.:-]{0,63}$').hasMatch(operation);
