import 'package:dashboard_contracts/dashboard_contracts.dart';

abstract interface class LocalPermissionAuthorizationPort
    implements PermissionAuthorizationPort {
  bool ownsSession(SessionRef session);

  bool ownsGrant(PermissionGrantRef grant);
}

/// Dispatches opaque grants only to the authority that issued their session
/// or reference. It never accepts a caller-provided source-kind boolean.
final class ProjectPermissionAuthorizationRouter
    implements PermissionAuthorizationPort {
  const ProjectPermissionAuthorizationRouter({
    required this.profiles,
    required this.localImports,
  });

  final PermissionAuthorizationPort profiles;
  final LocalPermissionAuthorizationPort? localImports;

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) {
    final local = localImports;
    return local != null && local.ownsSession(session)
        ? local.authorizeRead(session, scope, context)
        : profiles.authorizeRead(session, scope, context);
  }

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) {
    final local = localImports;
    return local != null && local.ownsGrant(grant)
        ? local.resolveCurrentGrant(grant, context)
        : profiles.resolveCurrentGrant(grant, context);
  }
}
