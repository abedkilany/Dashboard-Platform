import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'permission_invalidation_fanout.dart';

typedef PermissionSessionInvalidationCallback = Future<void> Function(
  PermissionInvalidationEvent event,
  OperationContext context,
);

/// Binds D02 session lifecycle invalidation without importing a connector
/// package into the permission engine. The host callback must invalidate only
/// sessions matching the supplied application scope and resource.
final class CallbackPermissionSessionInvalidator
    implements PermissionSessionInvalidationPort {
  const CallbackPermissionSessionInvalidator(this._invalidate);

  final PermissionSessionInvalidationCallback _invalidate;

  @override
  Future<void> invalidateSession(
    PermissionInvalidationEvent event,
    OperationContext context,
  ) async {
    context.checkActive();
    await _invalidate(event, context);
    context.checkActive();
  }
}
