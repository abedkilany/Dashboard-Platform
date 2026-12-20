import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

import 'permission_audit_panel.dart';

final class CurrentPermissionDialog extends StatefulWidget {
  const CurrentPermissionDialog({
    required this.resourceKind,
    required this.newContext,
    required this.readReport,
    super.key,
  });

  final String resourceKind;
  final OperationContext Function() newContext;
  final Future<EngineResult<PermissionReport>> Function(OperationContext)
  readReport;

  @override
  State<CurrentPermissionDialog> createState() =>
      _CurrentPermissionDialogState();
}

final class _CurrentPermissionDialogState
    extends State<CurrentPermissionDialog> {
  OperationContext? _active;
  PermissionReport? _report;
  Timer? _expiry;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_active != null) return;
    _expiry?.cancel();
    setState(() {
      _report = null;
      _message = null;
    });
    try {
      final operation = _active = widget.newContext();
      final result = await widget.readReport(operation);
      operation.checkActive();
      if (result is! EngineSuccess<PermissionReport>) {
        throw StateError('Permission evidence is unavailable.');
      }
      if (!mounted) return;
      final now = DateTime.now().toUtc();
      final expires = result.value.checkedAt.add(const Duration(seconds: 30));
      final deadline = expires.isBefore(operation.deadlineUtc)
          ? expires
          : operation.deadlineUtc;
      if (!deadline.isAfter(now))
        throw StateError('Permission evidence expired.');
      _report = result.value;
      _expiry = Timer(deadline.difference(now), () {
        if (!mounted) return;
        setState(() {
          _report = null;
          _message = 'Permission evidence expired. Check again.';
        });
      });
    } on Object {
      _message = 'Current permission evidence is unavailable.';
    } finally {
      _active = null;
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _active?.cancellation.cancel();
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Permissions for this ${widget.resourceKind}'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: switch (_report) {
          final report? => PermissionAuditPanel(
            report: report,
            onRecheck: _load,
          ),
          null when _active != null => const LinearProgressIndicator(),
          null => Text(_message ?? 'Checking permissions…'),
        },
      ),
    ),
    actions: [
      if (_report == null && _active == null)
        TextButton(onPressed: _load, child: const Text('Check again')),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
    ],
  );
}
