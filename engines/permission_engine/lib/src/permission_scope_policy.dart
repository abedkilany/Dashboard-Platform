import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Pure, fail-closed comparison of required operations to provider evidence.
PermissionReport comparePermissionScope({
  required RequiredScope required,
  required ObservedGrants observed,
  required DateTime checkedAt,
  required int revision,
}) {
  _validateScope(required);
  if (observed.schemaVersion != required.schemaVersion ||
      !_sameResource(observed.resource, required.resource)) {
    throw const PermissionScopeException('permission.scope_mismatch');
  }

  final evidence = _safeEvidence(observed.evidence);
  final evidenceAvailable = evidence.isNotEmpty;
  final grouped = <String, List<PermissionItem>>{};
  for (final item in observed.operations) {
    final operation = item.operation.trim();
    if (operation.isEmpty) {
      throw const PermissionScopeException('permission.invalid_operation');
    }
    grouped.putIfAbsent(operation, () => <PermissionItem>[]).add(item);
  }

  final requiredItems = <PermissionItem>[];
  for (final operation in required.operations) {
    final matches = grouped[operation] ?? const <PermissionItem>[];
    final state = !evidenceAvailable || matches.length != 1
        ? PermissionState.unknown
        : matches.single.state;
    requiredItems.add(PermissionItem(operation: operation, state: state));
  }

  final requiredSet = required.operations.toSet();
  final normalizedObserved = <PermissionItem>[];
  for (final entry in grouped.entries) {
    final duplicate = entry.value.length != 1;
    for (final item in entry.value) {
      normalizedObserved.add(
        PermissionItem(
          operation: entry.key,
          state: !evidenceAvailable || duplicate
              ? PermissionState.unknown
              : item.state,
        ),
      );
    }
  }

  final unknown = requiredItems
      .where((item) => item.state == PermissionState.unknown)
      .toList(growable: false);
  final excess = normalizedObserved
      .where(
        (item) =>
            !requiredSet.contains(item.operation) &&
            item.state == PermissionState.granted,
      )
      .toList(growable: false);

  return PermissionReport(
    scope: required,
    required: requiredItems,
    observed: normalizedObserved,
    unknown: unknown,
    excess: excess,
    evidence: evidence,
    checkedAt: checkedAt.toUtc(),
    revision: revision,
  );
}

/// True only when the report contains a positive, evidence-backed grant for
/// every operation in the exact required scope.
bool permissionReportAuthorizes(PermissionReport report) =>
    report.revision > 0 &&
    report.required.isNotEmpty &&
    report.evidence.isNotEmpty &&
    report.unknown.isEmpty &&
    report.required.every((item) => item.state == PermissionState.granted);

/// Risk classification for excess grants. This is warning metadata only and
/// never expands the application's allowed operation set.
bool isRiskyExcessOperation(String operation) {
  final normalized = operation.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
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

List<PermissionEvidence> _safeEvidence(List<PermissionEvidence> source) {
  final safe = <PermissionEvidence>[];
  for (final item in source) {
    final kind = item.kind.trim();
    final reference = item.reference.trim();
    if (kind.isEmpty ||
        kind.length > 64 ||
        reference.isEmpty ||
        reference.length > 160 ||
        _containsSensitiveMaterial(reference) ||
        _containsSensitiveMaterial(kind)) {
      continue;
    }
    safe.add(
      PermissionEvidence(
        kind: kind,
        reference: reference,
        observedAt: item.observedAt.toUtc(),
      ),
    );
  }
  return List<PermissionEvidence>.unmodifiable(safe);
}

bool _containsSensitiveMaterial(String value) =>
    RegExp(
      r'''(password|passwd|pwd|secret|token|access[_ -]?key|connection[_ -]?string)\s*[:=]|\b(select|insert|update|delete|alter|drop)\b|['"]''',
      caseSensitive: false,
    ).hasMatch(value);

void _validateScope(RequiredScope scope) {
  if (scope.schemaVersion != 1 ||
      scope.resource.kind.trim().isEmpty ||
      scope.resource.id.trim().isEmpty ||
      scope.operations.isEmpty ||
      scope.operations.any((operation) => operation.trim().isEmpty) ||
      scope.operations.toSet().length != scope.operations.length) {
    throw const PermissionScopeException('permission.invalid_scope');
  }
}

bool _sameResource(SecurityResource left, SecurityResource right) =>
    left.kind == right.kind && left.id == right.id;

final class PermissionScopeException implements Exception {
  const PermissionScopeException(this.code);
  final String code;
}
