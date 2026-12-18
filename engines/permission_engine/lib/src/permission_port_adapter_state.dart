part of 'permission_port_adapter.dart';

/// Stable in-memory lookup key for [PermissionPort.recheck]. It is valid only
/// for the same session and exact scope and is intentionally not persisted.
String permissionReportIdFor(
  SessionRef session,
  RequiredScope required,
  OperationContext context,
  SourceGenerationStamp generation,
) {
  final operations = List<String>.of(required.operations)..sort();
  return jsonEncode(<Object?>[
    context.projectId,
    context.principalId,
    context.roleId,
    session.value,
    required.schemaVersion.toString(),
    generation.projectId,
    generation.profileId,
    generation.incarnationId,
    generation.profileRevision,
    generation.sourceId,
    required.resource.kind,
    required.resource.id,
    ...operations,
  ]);
}

extension on PermissionPortAdapter {
  Future<SourceGenerationStamp?> _resolveGeneration(
    SessionRef session,
    OperationContext context,
  ) async {
    try {
      return await _generationForSession(session, context);
    } catch (_) {
      return null;
    }
  }

  bool _isKnownGeneration(
    SourceGenerationStamp generation,
    OperationContext context,
  ) =>
      context.projectId != null &&
      generation.projectId == context.projectId &&
      generation.profileId.isNotEmpty &&
      isValidProfileIncarnationId(generation.incarnationId) &&
      generation.profileRevision > 0 &&
      generation.sourceId != null &&
      generation.sourceId!.isNotEmpty;

  Future<bool> _isCurrentGeneration(
    SourceGenerationStamp expected,
    OperationContext context,
  ) async {
    if (!_isKnownGeneration(expected, context)) return false;
    try {
      context.checkActive();
      final profile = await _profiles.getById(expected.profileId, context);
      context.checkActive();
      return profile != null &&
          profile.projectId == context.projectId &&
          profile.id == expected.profileId &&
          profile.incarnationId == expected.incarnationId &&
          profile.revision == expected.profileRevision;
    } catch (_) {
      return false;
    }
  }

  void _validateRequired(RequiredScope required) {
    comparePermissionScope(
      required: required,
      observed: ObservedGrants(
        schemaVersion: required.schemaVersion,
        resource: required.resource,
        operations: const <PermissionItem>[],
        evidence: const <PermissionEvidence>[],
      ),
      checkedAt: _clock().toUtc(),
      revision: 0,
    );
  }

  bool _sameAuthorizationEvidence(
    PermissionReport previous,
    PermissionReport current,
  ) {
    if (previous.required.length != current.required.length ||
        previous.observed.length != current.observed.length ||
        previous.evidence.length != current.evidence.length) {
      return false;
    }
    bool sameItems(List<PermissionItem> left, List<PermissionItem> right) {
      final a = List<PermissionItem>.of(left)
        ..sort((x, y) => x.operation.compareTo(y.operation));
      final b = List<PermissionItem>.of(right)
        ..sort((x, y) => x.operation.compareTo(y.operation));
      for (var index = 0; index < a.length; index++) {
        if (a[index].operation != b[index].operation ||
            a[index].state != b[index].state) {
          return false;
        }
      }
      return true;
    }

    final a = List<PermissionEvidence>.of(previous.evidence)
      ..sort(_compareEvidence);
    final b = List<PermissionEvidence>.of(current.evidence)
      ..sort(_compareEvidence);
    for (var index = 0; index < a.length; index++) {
      if (a[index].kind != b[index].kind ||
          a[index].reference != b[index].reference) {
        return false;
      }
    }
    return sameItems(previous.required, current.required) &&
        sameItems(previous.observed, current.observed);
  }

  bool _sameRequiredScope(RequiredScope left, RequiredScope right) {
    if (left.schemaVersion != right.schemaVersion ||
        left.resource.kind != right.resource.kind ||
        left.resource.id != right.resource.id ||
        left.operations.length != right.operations.length) {
      return false;
    }
    final operations = List<String>.of(left.operations)..sort();
    final expected = List<String>.of(right.operations)..sort();
    for (var index = 0; index < operations.length; index++) {
      if (operations[index] != expected[index]) return false;
    }
    return true;
  }

  int _compareEvidence(PermissionEvidence left, PermissionEvidence right) {
    final kind = left.kind.compareTo(right.kind);
    return kind != 0 ? kind : left.reference.compareTo(right.reference);
  }
}

final class _TrackedScope {
  _TrackedScope({
    required this.session,
    required this.required,
    required this.generation,
    required this.report,
    required this.revision,
    required this.invalidatedRevision,
  });

  final SessionRef session;
  final RequiredScope required;
  final SourceGenerationStamp generation;
  final PermissionReport report;
  final int revision;
  int invalidatedRevision;
}
