import 'dart:async';
import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'permission_policy_repository.dart';
import 'permission_scope_policy.dart';

part 'permission_port_adapter_state.dart';

/// Supplied by the composition root from the provider's captured session
/// registry. It returns the immutable generation captured when the session was
/// opened; the engine independently checks the profile store on every boundary.
typedef PermissionSessionGenerationReader =
    Future<SourceGenerationStamp?> Function(
      SessionRef session,
      OperationContext context,
    );

/// Invalidates all active sessions, in-flight results and caches for this exact
/// source generation and permission scope. Implementations must fail closed.
abstract interface class PermissionStateInvalidator {
  Future<void> invalidate({
    required SessionRef session,
    required SecurityResource resource,
    required SourceGenerationStamp previousGeneration,
    required SourceGenerationStamp currentGeneration,
    required int previousRevision,
    required int currentRevision,
    required OperationContext context,
  });
}

/// Generation-aware implementation of the D01 PermissionPort.
final class PermissionPortAdapter implements PermissionPort {
  PermissionPortAdapter({
    required ConnectorPort connector,
    required ConnectionProfilePort profiles,
    required PermissionPolicyRepository policies,
    required PermissionSessionGenerationReader generationForSession,
    required PermissionStateInvalidator invalidator,
    DateTime Function()? clock,
  }) : _connector = connector,
       _profiles = profiles,
       _policies = policies,
       _generationForSession = generationForSession,
       _invalidator = invalidator,
       _clock = clock ?? DateTime.now;

  final ConnectorPort _connector;
  final ConnectionProfilePort _profiles;
  final PermissionPolicyRepository _policies;
  final PermissionSessionGenerationReader _generationForSession;
  final PermissionStateInvalidator _invalidator;
  final DateTime Function() _clock;
  final Map<String, _TrackedScope> _scopes = <String, _TrackedScope>{};
  final Map<String, Future<void>> _locks = <String, Future<void>>{};

  @override
  Future<EngineResult<PermissionReport>> evaluate(
    SessionRef session,
    RequiredScope required,
    OperationContext context,
  ) => _serialized(
    _evaluationKey(session, required, context),
    () => _evaluate(session, required, context),
  );

  Future<EngineResult<PermissionReport>> _evaluate(
    SessionRef session,
    RequiredScope required,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      _validateRequired(required);
      final generation = await _resolveGeneration(session, context);
      if (generation == null || !_isKnownGeneration(generation, context)) {
        return _failure('permission.generation_unknown');
      }
      if (!await _isCurrentGeneration(generation, context)) {
        return _failure('permission.generation_stale');
      }
      final policy = await _policies.read(
        profileId: generation.profileId,
        resource: required.resource,
        context: context,
      );
      if (policy == null ||
          policy.generation != generation ||
          !_sameRequiredScope(policy.scope, required)) {
        return _failure('permission.policy_missing_or_stale');
      }

      final grantResult = await _connector.grants(
        session,
        required.resource,
        context,
      );
      context.checkActive();
      if (grantResult is EngineFailed<ObservedGrants>) {
        // Do not turn absent provider evidence into a denied or granted state.
        return EngineResult<PermissionReport>.failure(grantResult.failure);
      }
      final observed = (grantResult as EngineSuccess<ObservedGrants>).value;

      if (!await _isCurrentGeneration(generation, context)) {
        return _failure('permission.generation_changed_during_check');
      }
      final latestPolicy = await _policies.read(
        profileId: generation.profileId,
        resource: required.resource,
        context: context,
      );
      if (latestPolicy == null ||
          latestPolicy.generation != generation ||
          latestPolicy.revision != policy.revision ||
          !_sameRequiredScope(latestPolicy.scope, required)) {
        return _failure('permission.policy_changed_during_check');
      }
      final reportKey = permissionReportIdFor(
        session,
        required,
        context,
        generation,
      );
      final tracked = _scopes[reportKey];
      final previous = tracked?.report;
      final candidate = comparePermissionScope(
        required: required,
        observed: observed,
        checkedAt: _clock().toUtc(),
        revision: tracked?.revision ?? 1,
      );
      final changed =
          previous != null &&
          (tracked!.generation != generation ||
              !_sameAuthorizationEvidence(previous, candidate));
      final revision = previous == null
          ? 1
          : changed
          ? tracked!.revision + 1
          : tracked!.revision;
      final report = comparePermissionScope(
        required: required,
        observed: observed,
        checkedAt: candidate.checkedAt,
        revision: revision,
      );
      final next = _TrackedScope(
        session: session,
        required: required,
        generation: generation,
        report: report,
        revision: revision,
        invalidatedRevision: previous == null
            ? revision
            : tracked!.invalidatedRevision,
      );
      _scopes[reportKey] = next;

      if (tracked != null && next.invalidatedRevision < next.revision) {
        await _invalidator.invalidate(
          session: session,
          resource: required.resource,
          previousGeneration: tracked.generation,
          currentGeneration: generation,
          previousRevision: next.invalidatedRevision,
          currentRevision: next.revision,
          context: context,
        );
        next.invalidatedRevision = next.revision;
      }

      context.checkActive();
      if (!await _isCurrentGeneration(generation, context)) {
        return _failure('permission.generation_changed_before_handoff');
      }
      final handoffPolicy = await _policies.read(
        profileId: generation.profileId,
        resource: required.resource,
        context: context,
      );
      if (handoffPolicy == null ||
          handoffPolicy.generation != generation ||
          handoffPolicy.revision != policy.revision ||
          !_sameRequiredScope(handoffPolicy.scope, required)) {
        return _failure('permission.policy_changed_before_handoff');
      }
      if (next.invalidatedRevision < next.revision) {
        return _failure('permission.invalidation_pending');
      }
      return EngineResult<PermissionReport>.success(report);
    } on PermissionScopeException catch (error) {
      return _failure(error.code);
    } on OperationCancelled {
      return _failure('operation.cancelled');
    } on OperationDeadlineExceeded {
      return _failure('operation.deadline_exceeded', retryable: true);
    } catch (_) {
      return _failure('permission.check_failed', retryable: true);
    }
  }

  @override
  Future<EngineResult<PermissionReport>> recheck(
    String reportId,
    OperationContext context,
  ) async {
    final tracked = _scopes[reportId];
    if (tracked == null) return _failure('permission.report_unknown');
    return evaluate(tracked.session, tracked.required, context);
  }

  @override
  Future<EngineResult<PermissionReport>> compare(
    PermissionReport observed,
    RequiredScope required,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      _validateRequired(required);
      final observedSnapshot = ObservedGrants(
        schemaVersion: observed.scope.schemaVersion,
        resource: observed.scope.resource,
        operations: observed.observed,
        evidence: observed.evidence,
      );
      // revision 0 marks this local comparison as non-authoritative. It may be
      // displayed, but permissionReportAuthorizes() will reject it.
      final report = comparePermissionScope(
        required: required,
        observed: observedSnapshot,
        checkedAt: _clock().toUtc(),
        revision: 0,
      );
      return EngineResult<PermissionReport>.success(report);
    } on PermissionScopeException catch (error) {
      return _failure(error.code);
    } on OperationCancelled {
      return _failure('operation.cancelled');
    } on OperationDeadlineExceeded {
      return _failure('operation.deadline_exceeded', retryable: true);
    } catch (_) {
      return _failure('permission.comparison_failed');
    }
  }

  EngineResult<PermissionReport> _failure(
    String code, {
    bool retryable = false,
  }) => EngineResult<PermissionReport>.failure(
    EngineFailure(
      code: code,
      message: 'Permission check unavailable.',
      retryable: retryable,
    ),
  );

  String _evaluationKey(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) {
    final operations = List<String>.of(scope.operations)..sort();
    return jsonEncode(<Object?>[
      context.projectId,
      context.principalId,
      context.roleId,
      session.value,
      scope.schemaVersion,
      scope.resource.kind,
      scope.resource.id,
      operations,
    ]);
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
