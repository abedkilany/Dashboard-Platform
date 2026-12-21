part of 'permission_authorization_adapter.dart';

extension _PermissionAuthorizationAdapterHelpers
    on PermissionAuthorizationAdapter {
  bool _authorizes(ObservedGrants observed, RequiredScope scope) {
    final report = comparePermissionScope(
      required: scope,
      observed: observed,
      checkedAt: _clock().toUtc(),
      revision: 1,
    );
    if (!permissionReportAuthorizes(report)) return false;
    for (final operation in scope.operations) {
      final evidence = observed.evidence
          .where(
            (item) => item.kind == 'grant:$operation' && _isSafeEvidence(item),
          )
          .toList();
      if (evidence.length != 1) return false;
    }
    return true;
  }

  bool _isSafeEvidence(PermissionEvidence evidence) {
    final kind = evidence.kind.trim();
    final reference = evidence.reference.trim();
    return kind.isNotEmpty &&
        kind.length <= 64 &&
        reference.isNotEmpty &&
        reference.length <= 160 &&
        !RegExp(
          r'(password|passwd|pwd|secret|token|connection[_ -]?string|\bselect\b|\bupdate\b|\bdrop\b)',
          caseSensitive: false,
        ).hasMatch('$kind $reference') &&
        !reference.contains(RegExp('[\"\\\']'));
  }

  bool _sameObservation(ObservedGrants left, ObservedGrants right) {
    if (left.schemaVersion != right.schemaVersion ||
        !this._sameResource(left.resource, right.resource) ||
        left.operations.length != right.operations.length ||
        left.evidence.length != right.evidence.length)
      return false;
    final a =
        left.operations
            .map((item) => '${item.operation}:${item.state.name}')
            .toList()
          ..sort();
    final b =
        right.operations
            .map((item) => '${item.operation}:${item.state.name}')
            .toList()
          ..sort();
    final ae =
        left.evidence.map((item) => '${item.kind}:${item.reference}').toList()
          ..sort();
    final be =
        right.evidence.map((item) => '${item.kind}:${item.reference}').toList()
          ..sort();
    return this._sameStrings(a, b) && this._sameStrings(ae, be);
  }

  bool _sameStrings(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _sameContext(
    _RegisteredPermissionGrant grant,
    OperationContext context,
  ) =>
      context.projectId == grant.contextProjectId &&
      context.principalId == grant.contextPrincipalId &&
      context.roleId == grant.contextRoleId &&
      context.sourceScope.contains(grant.snapshot.generation.sourceId);

  bool _knownGeneration(
    SourceGenerationStamp generation,
    OperationContext context,
  ) =>
      context.projectId != null &&
      generation.projectId == context.projectId &&
      generation.profileId.isNotEmpty &&
      isValidProfileIncarnationId(generation.incarnationId) &&
      generation.profileRevision > 0 &&
      (generation.sourceId?.isNotEmpty ?? false) &&
      context.sourceScope.contains(generation.sourceId);

  Future<bool> _isCurrentGeneration(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final profile = await _profiles.getById(generation.profileId, context);
      context.checkActive();
      return profile != null &&
          profile.projectId == generation.projectId &&
          profile.id == generation.profileId &&
          profile.incarnationId == generation.incarnationId &&
          profile.revision == generation.profileRevision;
    } catch (_) {
      return false;
    }
  }

  String _scopeKey(
    OperationContext context,
    SessionRef session,
    SourceGenerationStamp generation,
    PermissionSessionIdentity identity,
    RequiredScope scope,
  ) {
    final operations = List<String>.of(scope.operations)..sort();
    return jsonEncode(<Object?>[
      context.projectId,
      context.principalId,
      context.roleId,
      identity.principalId,
      identity.roleId,
      session.value,
      generation.projectId,
      generation.profileId,
      generation.incarnationId,
      generation.profileRevision,
      generation.sourceId,
      scope.resource.kind,
      scope.resource.id,
      operations,
    ]);
  }

  bool _sameScope(RequiredScope left, RequiredScope right) =>
      left.schemaVersion == right.schemaVersion &&
      this._sameResource(left.resource, right.resource) &&
      left.operations.length == right.operations.length &&
      (List<String>.of(left.operations)..sort()).join('\u0000') ==
          (List<String>.of(right.operations)..sort()).join('\u0000');

  bool _sameResource(SecurityResource left, SecurityResource right) =>
      left.kind == right.kind && left.id == right.id;

  void _validateInput(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) {
    if (session.value.isEmpty ||
        context.projectId == null ||
        context.projectId!.isEmpty ||
        context.principalId == null ||
        context.principalId!.isEmpty ||
        (context.roleId?.isEmpty ?? false))
      throw const _PermissionAuthorizationException();
    final readOperations = switch (scope.resource.kind) {
      ReadPermissionOperations.sourceResource ||
      ReadPermissionOperations.databaseResource => const {
        ReadPermissionOperations.catalogRead,
      },
      ReadPermissionOperations.tableResource => const {
        ReadPermissionOperations.previewRead,
        ReadPermissionOperations.queryRead,
        ReadPermissionOperations.importRead,
      },
      _ => const <String>{},
    };
    if (!scope.operations.every(readOperations.contains)) {
      throw const _PermissionAuthorizationException();
    }
    comparePermissionScope(
      required: scope,
      observed: ObservedGrants(
        schemaVersion: scope.schemaVersion,
        resource: scope.resource,
        operations: const <PermissionItem>[],
        evidence: const <PermissionEvidence>[],
      ),
      checkedAt: _clock().toUtc(),
      revision: 0,
    );
  }

  void _revokeKey(String key) {
    _grants.removeWhere((_, registered) => registered.key == key);
  }

  Future<T> _serialized<T>(String key, Future<T> Function() action) async {
    final previous = _locks[key] ?? Future<void>.value();
    final release = Completer<void>();
    final tail = previous.then((_) => release.future);
    _locks[key] = tail;
    await previous;
    try {
      return await action();
    } finally {
      release.complete();
      if (identical(_locks[key], tail)) _locks.remove(key);
    }
  }
}

final class _Candidate {
  const _Candidate({
    required this.key,
    required this.session,
    required this.generation,
    required this.identity,
    required this.policy,
    required this.scope,
    required this.observed,
  });
  final String key;
  final SessionRef session;
  final SourceGenerationStamp generation;
  final PermissionSessionIdentity identity;
  final StoredPermissionPolicy policy;
  final RequiredScope scope;
  final ObservedGrants observed;
}

final class _AuthorizationState {
  const _AuthorizationState({
    required this.generation,
    required this.policyRevision,
    required this.observation,
    required this.revision,
  });
  final SourceGenerationStamp generation;
  final int policyRevision;
  final ObservedGrants observation;
  final int revision;
}

final class _RegisteredPermissionGrant {
  const _RegisteredPermissionGrant({
    required this.key,
    required this.session,
    required this.scope,
    required this.contextProjectId,
    required this.contextPrincipalId,
    required this.contextRoleId,
    required this.snapshot,
    required this.observation,
  });
  final String key;
  final SessionRef session;
  final RequiredScope scope;
  final String contextProjectId;
  final String contextPrincipalId;
  final String? contextRoleId;
  final PermissionGrantSnapshot snapshot;
  final ObservedGrants observation;
}

final class _PermissionAuthorizationException implements Exception {
  const _PermissionAuthorizationException();
}
