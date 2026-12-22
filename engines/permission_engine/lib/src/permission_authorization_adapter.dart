import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'permission_policy_repository.dart';
import 'permission_port_adapter.dart';
import 'permission_scope_policy.dart';

part 'permission_authorization_adapter_state.dart';

final class PermissionSessionIdentity {
  const PermissionSessionIdentity({required this.principalId, this.roleId});

  final String principalId;
  final String? roleId;
}

typedef PermissionSessionIdentityReader =
    Future<PermissionSessionIdentity?> Function(
      SessionRef session,
      OperationContext context,
    );

/// Enforces the public read-grant contract using serialized, process-local state.
final class PermissionAuthorizationAdapter
    implements PermissionAuthorizationPort {
  PermissionAuthorizationAdapter({
    required ConnectorPort connector,
    required ConnectionProfilePort profiles,
    required PermissionPolicyRepository policies,
    required PermissionSessionGenerationReader generationForSession,
    required PermissionSessionIdentityReader identityForSession,
    required PermissionStateInvalidator invalidator,
    DateTime Function()? clock,
    PermissionGrantRef Function()? newReference,
  }) : _connector = connector,
       _profiles = profiles,
       _policies = policies,
       _generationForSession = generationForSession,
       _identityForSession = identityForSession,
       _invalidator = invalidator,
       _clock = clock ?? DateTime.now,
       _newReference = newReference ?? _secureReference;

  final ConnectorPort _connector;
  final ConnectionProfilePort _profiles;
  final PermissionPolicyRepository _policies;
  final PermissionSessionGenerationReader _generationForSession;
  final PermissionSessionIdentityReader _identityForSession;
  final PermissionStateInvalidator _invalidator;
  final DateTime Function() _clock;
  final PermissionGrantRef Function() _newReference;
  final Map<String, _AuthorizationState> _states =
      <String, _AuthorizationState>{};
  final Map<String, _RegisteredPermissionGrant> _grants =
      <String, _RegisteredPermissionGrant>{};
  final Map<String, Future<void>> _locks = <String, Future<void>>{};

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      this._validateInput(session, scope, context);
      final candidate = await _readCandidate(session, scope, context);
      if (candidate == null)
        return _refFailure('permission.authority_unavailable');
      return await this._serialized(candidate.key, () async {
        final current = await _readCandidate(session, scope, context);
        if (current == null ||
            current.key != candidate.key ||
            current.policy.revision != candidate.policy.revision ||
            current.generation != candidate.generation ||
            current.identity.principalId != candidate.identity.principalId ||
            current.identity.roleId != candidate.identity.roleId) {
          this._revokeKey(candidate.key);
          return _refFailure('permission.authority_changed');
        }
        if (!this._authorizes(current.observed, scope)) {
          await _recordRevocation(current, context);
          return _refFailure('permission.grant_unknown_or_denied');
        }
        final state = await _advance(current, context);
        if (state == null)
          return _refFailure('permission.invalidation_pending');
        final now = _clock().toUtc();
        final expiresAt = now.add(const Duration(seconds: 30));
        final ref = _newReference();
        final snapshot = PermissionGrantSnapshot(
          ref: ref,
          session: session,
          generation: current.generation,
          principalId: current.identity.principalId,
          roleId: current.identity.roleId,
          scope: scope,
          policyRevision: current.policy.revision,
          grantRevision: state.revision,
          checkedAt: now,
          expiresAt: expiresAt,
        );
        _grants[ref.value] = _RegisteredPermissionGrant(
          key: current.key,
          session: session,
          scope: scope,
          contextProjectId: context.projectId!,
          contextPrincipalId: context.principalId!,
          contextRoleId: context.roleId,
          snapshot: snapshot,
          observation: current.observed,
        );
        return EngineResult<PermissionGrantRef>.success(ref);
      });
    } on OperationCancelled {
      return _refFailure('operation.cancelled');
    } on OperationDeadlineExceeded {
      return _refFailure('operation.deadline_exceeded', retryable: true);
    } catch (_) {
      return _refFailure('permission.authority_unavailable', retryable: true);
    }
  }

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final registered = _grants[grant.value];
      if (registered == null || !this._sameContext(registered, context)) {
        return _snapshotFailure('permission.grant_unknown');
      }
      return await this._serialized(registered.key, () async {
        final current = await _readCandidate(
          registered.session,
          registered.scope,
          context,
        );
        if (current == null) {
          await _revokeRegistered(registered, context);
          return _snapshotFailure('permission.grant_stale_or_revoked');
        }
        if (current.key != registered.key ||
            current.identity.principalId != registered.snapshot.principalId ||
            current.identity.roleId != registered.snapshot.roleId ||
            !this._sameScope(current.policy.scope, registered.scope) ||
            current.policy.revision != registered.snapshot.policyRevision ||
            current.generation != registered.snapshot.generation ||
            !this._authorizes(current.observed, registered.scope)) {
          this._revokeKey(registered.key);
          await _recordRevocation(current, context);
          return _snapshotFailure('permission.grant_stale_or_revoked');
        }
        final state = await _advance(current, context);
        if (state == null ||
            state.revision != registered.snapshot.grantRevision ||
            !this._sameObservation(current.observed, registered.observation)) {
          this._revokeKey(registered.key);
          return _snapshotFailure('permission.grant_revision_changed');
        }
        final now = _clock().toUtc();
        if (!registered.snapshot.expiresAt.isAfter(now)) {
          _grants.remove(grant.value);
          return _snapshotFailure('permission.grant_expired');
        }
        final latest = await _readCandidate(
          registered.session,
          registered.scope,
          context,
        );
        if (latest == null ||
            latest.key != registered.key ||
            latest.policy.revision != registered.snapshot.policyRevision ||
            latest.generation != registered.snapshot.generation ||
            !this._sameObservation(latest.observed, registered.observation) ||
            !this._authorizes(latest.observed, registered.scope)) {
          this._revokeKey(registered.key);
          if (latest != null) await _recordRevocation(latest, context);
          return _snapshotFailure('permission.grant_changed_before_handoff');
        }
        return EngineResult<PermissionGrantSnapshot>.success(
          registered.snapshot,
        );
      });
    } on OperationCancelled {
      return _snapshotFailure('operation.cancelled');
    } on OperationDeadlineExceeded {
      return _snapshotFailure('operation.deadline_exceeded', retryable: true);
    } catch (_) {
      return _snapshotFailure(
        'permission.authority_unavailable',
        retryable: true,
      );
    }
  }

  Future<_Candidate?> _readCandidate(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async {
    context.checkActive();
    final generation = await _generationForSession(session, context);
    final identity = await _identityForSession(session, context);
    if (generation == null ||
        identity == null ||
        !this._knownGeneration(generation, context) ||
        identity.principalId.isEmpty ||
        context.principalId == null ||
        context.principalId != identity.principalId ||
        context.roleId != identity.roleId ||
        !await this._isCurrentGeneration(generation, context))
      return null;
    final policy = await _policies.read(
      profileId: generation.profileId,
      resource: scope.resource,
      context: context,
    );
    if (policy == null ||
        policy.generation != generation ||
        !this._sameScope(policy.scope, scope))
      return null;
    final result = await _connector.grants(session, scope.resource, context);
    context.checkActive();
    if (result is EngineFailed<ObservedGrants>) return null;
    final observed = (result as EngineSuccess<ObservedGrants>).value;
    if (!this._sameResource(observed.resource, scope.resource) ||
        observed.schemaVersion != scope.schemaVersion)
      return null;
    if (!await this._isCurrentGeneration(generation, context)) return null;
    final latestPolicy = await _policies.read(
      profileId: generation.profileId,
      resource: scope.resource,
      context: context,
    );
    if (latestPolicy == null ||
        latestPolicy.revision != policy.revision ||
        latestPolicy.generation != generation ||
        !this._sameScope(latestPolicy.scope, scope)) {
      return null;
    }
    final key = this._scopeKey(context, session, generation, identity, scope);
    return _Candidate(
      key: key,
      session: session,
      generation: generation,
      identity: identity,
      policy: policy,
      scope: scope,
      observed: observed,
    );
  }

  Future<_AuthorizationState?> _advance(
    _Candidate candidate,
    OperationContext context,
  ) async {
    final previous = _states[candidate.key];
    final changed =
        previous != null &&
        (previous.policyRevision != candidate.policy.revision ||
            previous.generation != candidate.generation ||
            !this._sameObservation(previous.observation, candidate.observed));
    final nextRevision = previous == null
        ? 1
        : changed
        ? previous.revision + 1
        : previous.revision;
    if (previous != null && changed) {
      this._revokeKey(candidate.key);
      try {
        await _invalidator.invalidate(
          session: candidate.session,
          resource: candidate.scope.resource,
          previousGeneration: previous.generation,
          currentGeneration: candidate.generation,
          previousRevision: previous.revision,
          currentRevision: nextRevision,
          context: context,
        );
      } catch (_) {
        return null;
      }
    }
    final reread = await _readCandidate(
      candidate.session,
      candidate.scope,
      context,
    );
    if (reread == null ||
        reread.key != candidate.key ||
        reread.policy.revision != candidate.policy.revision ||
        reread.generation != candidate.generation ||
        !this._sameObservation(reread.observed, candidate.observed) ||
        !this._authorizes(reread.observed, candidate.scope))
      return null;
    final next = _AuthorizationState(
      generation: candidate.generation,
      policyRevision: candidate.policy.revision,
      observation: candidate.observed,
      revision: nextRevision,
    );
    if (!identical(_states[candidate.key], previous)) return null;
    _states[candidate.key] = next;
    return next;
  }

  Future<void> _recordRevocation(
    _Candidate current,
    OperationContext context,
  ) async {
    final previous = _states[current.key];
    final next = _AuthorizationState(
      generation: current.generation,
      policyRevision: current.policy.revision,
      observation: current.observed,
      revision: (previous?.revision ?? 0) + 1,
    );
    this._revokeKey(current.key);
    if (previous != null) {
      try {
        await _invalidator.invalidate(
          session: current.session,
          resource: current.scope.resource,
          previousGeneration: previous.generation,
          currentGeneration: current.generation,
          previousRevision: previous.revision,
          currentRevision: next.revision,
          context: context,
        );
      } catch (_) {
        // The state stays revoked; a failed invalidation cannot restore a grant.
      }
    }
    _states[current.key] = next;
  }

  Future<void> _revokeRegistered(
    _RegisteredPermissionGrant registered,
    OperationContext context,
  ) async {
    final previous = _states[registered.key];
    this._revokeKey(registered.key);
    if (previous == null) return;
    final nextRevision = previous.revision + 1;
    try {
      await _invalidator.invalidate(
        session: registered.session,
        resource: registered.scope.resource,
        previousGeneration: previous.generation,
        currentGeneration: previous.generation,
        previousRevision: previous.revision,
        currentRevision: nextRevision,
        context: context,
      );
    } catch (_) {
      // References remain revoked even if one or more consumers miss the event.
    }
    _states[registered.key] = _AuthorizationState(
      generation: previous.generation,
      policyRevision: previous.policyRevision,
      observation: previous.observation,
      revision: nextRevision,
    );
  }

  static PermissionGrantRef _secureReference() {
    final random = Random.secure();
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-';
    return PermissionGrantRef(
      List<String>.generate(
        40,
        (_) => alphabet[random.nextInt(alphabet.length)],
      ).join(),
    );
  }

  EngineResult<PermissionGrantRef> _refFailure(
    String code, {
    bool retryable = false,
  }) => EngineResult<PermissionGrantRef>.failure(
    EngineFailure(
      code: code,
      message: 'Permission authorization is unavailable.',
      retryable: retryable,
    ),
  );

  EngineResult<PermissionGrantSnapshot> _snapshotFailure(
    String code, {
    bool retryable = false,
  }) => EngineResult<PermissionGrantSnapshot>.failure(
    EngineFailure(
      code: code,
      message: 'Permission authorization is unavailable.',
      retryable: retryable,
    ),
  );
}
