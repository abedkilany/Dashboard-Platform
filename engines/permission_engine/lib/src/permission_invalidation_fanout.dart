import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'permission_port_adapter.dart';

final class PermissionInvalidationEvent {
  const PermissionInvalidationEvent({
    required this.session,
    required this.resource,
    required this.previousGeneration,
    required this.currentGeneration,
    required this.previousRevision,
    required this.currentRevision,
  });

  final SessionRef session;
  final SecurityResource resource;
  final SourceGenerationStamp previousGeneration;
  final SourceGenerationStamp currentGeneration;
  final int previousRevision;
  final int currentRevision;
}

abstract interface class PermissionSessionInvalidationPort {
  Future<void> invalidateSession(
    PermissionInvalidationEvent event,
    OperationContext context,
  );
}

abstract interface class PermissionResultInvalidationPort {
  Future<void> discardResults(
    PermissionInvalidationEvent event,
    OperationContext context,
  );
}

abstract interface class PermissionCacheInvalidationPort {
  Future<void> invalidateCache(
    PermissionInvalidationEvent event,
    OperationContext context,
  );
}

/// Fan-out for permission changes. Every target is attempted; the caller only
/// receives success when sessions, pending results and caches all acknowledge
/// invalidation. Targets must be idempotent because a partial failure is retried.
final class CompositePermissionStateInvalidator
    implements PermissionStateInvalidator {
  const CompositePermissionStateInvalidator({
    required PermissionSessionInvalidationPort sessions,
    required PermissionResultInvalidationPort results,
    required PermissionCacheInvalidationPort caches,
  }) : _sessions = sessions,
       _results = results,
       _caches = caches;

  final PermissionSessionInvalidationPort _sessions;
  final PermissionResultInvalidationPort _results;
  final PermissionCacheInvalidationPort _caches;

  @override
  Future<void> invalidate({
    required SessionRef session,
    required SecurityResource resource,
    required SourceGenerationStamp previousGeneration,
    required SourceGenerationStamp currentGeneration,
    required int previousRevision,
    required int currentRevision,
    required OperationContext context,
  }) async {
    final event = PermissionInvalidationEvent(
      session: session,
      resource: resource,
      previousGeneration: previousGeneration,
      currentGeneration: currentGeneration,
      previousRevision: previousRevision,
      currentRevision: currentRevision,
    );
    var failed = false;
    for (final action in <Future<void> Function()>[
      () => _sessions.invalidateSession(event, context),
      () => _results.discardResults(event, context),
      () => _caches.invalidateCache(event, context),
    ]) {
      try {
        context.checkActive();
        await action();
      } catch (_) {
        failed = true;
      }
    }
    if (failed) throw const PermissionInvalidationIncompleteException();
  }
}

final class PermissionInvalidationIncompleteException implements Exception {
  const PermissionInvalidationIncompleteException();
}
