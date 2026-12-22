import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

/// Read-only presentation of effective permissions and provider evidence.
/// The parent injects recheck behavior; this widget never probes a provider.
final class PermissionAuditPanel extends StatelessWidget {
  const PermissionAuditPanel({required this.report, this.onRecheck, super.key});

  final PermissionReport report;
  final VoidCallback? onRecheck;

  @override
  Widget build(BuildContext context) {
    final canUse = _reportAuthorizes(report);
    final risky = report.excess
        .where((item) => _isRisky(item.operation))
        .toList(growable: false);

    return Semantics(
      container: true,
      label: 'Effective source permissions',
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Effective permissions',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (onRecheck != null)
                    IconButton(
                      onPressed: onRecheck,
                      tooltip: 'Recheck permissions',
                      icon: const Icon(Icons.refresh),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              _StatusBanner(
                label: canUse
                    ? 'Required access is confirmed'
                    : 'Access is unknown or incomplete',
                icon: canUse ? Icons.verified_user : Icons.block,
                isWarning: !canUse,
              ),
              const SizedBox(height: 12),
              Text('Required operations'),
              for (final item in report.required) _PermissionRow(item: item),
              if (report.unknown.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                const _StatusBanner(
                  label: 'Unknown permissions block access',
                  icon: Icons.help_outline,
                  isWarning: true,
                ),
              ],
              if (report.excess.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                _StatusBanner(
                  label: risky.isEmpty
                      ? 'Additional grants were detected'
                      : 'Excess write or administrator grants need review',
                  icon: Icons.warning_amber,
                  isWarning: true,
                ),
                for (final item in report.excess)
                  _PermissionRow(item: item, prefix: 'Excess'),
              ],
              const SizedBox(height: 12),
              _EvidenceDrawer(evidence: report.evidence),
              Text('Checked ${report.checkedAt.toLocal()}'),
              Text('Permission revision ${report.revision}'),
            ],
          ),
        ),
      ),
    );
  }
}

final class _PermissionRow extends StatelessWidget {
  const _PermissionRow({required this.item, this.prefix});

  final PermissionItem item;
  final String? prefix;

  @override
  Widget build(BuildContext context) {
    final isGranted = item.state == PermissionState.granted;
    final isUnknown = item.state == PermissionState.unknown;
    final color = isUnknown
        ? Theme.of(context).colorScheme.error
        : isGranted
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.error;
    final label = isUnknown
        ? 'Unknown'
        : isGranted
        ? 'Granted'
        : 'Denied';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Semantics(
        label: '${prefix ?? 'Required'} ${item.operation}: $label',
        child: Row(
          children: <Widget>[
            Icon(
              isUnknown
                  ? Icons.help_outline
                  : isGranted
                  ? Icons.check_circle_outline
                  : Icons.cancel_outlined,
              size: 18,
              color: color,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text('${prefix ?? 'Required'}: ${item.operation}')),
            Text(label, style: TextStyle(color: color)),
          ],
        ),
      ),
    );
  }
}

final class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.label,
    required this.icon,
    required this.isWarning,
  });

  final String label;
  final IconData icon;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = isWarning ? scheme.errorContainer : scheme.primaryContainer;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(10),
      child: Row(
        children: <Widget>[
          Icon(
            icon,
            color: isWarning
                ? scheme.onErrorContainer
                : scheme.onPrimaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(label)),
        ],
      ),
    );
  }
}

final class _EvidenceDrawer extends StatelessWidget {
  const _EvidenceDrawer({required this.evidence});

  final List<PermissionEvidence> evidence;

  @override
  Widget build(BuildContext context) {
    final safe = evidence.where(_isSafeEvidence).toList(growable: false);
    return ExpansionTile(
      title: Text('Redacted evidence (${safe.length})'),
      children: safe.isEmpty
          ? const <Widget>[ListTile(title: Text('No safe evidence available'))]
          : safe
                .map(
                  (item) => ListTile(
                    title: Text(item.kind),
                    subtitle: Text(item.reference),
                    trailing: Text(item.observedAt.toLocal().toString()),
                  ),
                )
                .toList(growable: false),
    );
  }
}

bool _isRisky(String operation) {
  final normalized = operation.toLowerCase().replaceAll(
    RegExp(r'[^a-z0-9]'),
    '',
  );
  return const <String>{
    'write',
    'insert',
    'update',
    'delete',
    'merge',
    'truncate',
    'alter',
    'drop',
    'create',
    'execute',
    'exec',
    'admin',
    'owner',
    'control',
    'dbowner',
    'sysadmin',
  }.any((verb) => normalized == verb || normalized.contains(verb));
}

bool _isSafeEvidence(PermissionEvidence item) =>
    item.kind.trim().isNotEmpty &&
    item.kind.length <= 64 &&
    item.reference.trim().isNotEmpty &&
    item.reference.length <= 160 &&
    !RegExp(
      r'''(password|passwd|pwd|secret|token|access[_ -]?key|connection[_ -]?string)\s*[:=]|\b(select|insert|update|delete|alter|drop)\b|['"]''',
      caseSensitive: false,
    ).hasMatch(item.kind + ' ' + item.reference);

bool _reportAuthorizes(PermissionReport report) =>
    report.revision > 0 &&
    report.required.isNotEmpty &&
    report.unknown.isEmpty &&
    report.required.every(
      (item) =>
          item.state == PermissionState.granted &&
          report.evidence
                  .where(
                    (evidence) =>
                        evidence.kind == 'grant:${item.operation}' &&
                        _isSafeEvidence(evidence),
                  )
                  .length ==
              1,
    );
