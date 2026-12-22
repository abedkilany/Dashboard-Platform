import 'package:dashboard_connector_sqlite/sqlite.dart';
import 'package:dashboard_security_engine/security_engine.dart';

/// Composes native SQLite snapshot reads with current project privacy and the
/// host's table/column permission policy.
NativeSqliteSnapshotSource composeProjectSqliteSource({
  required ConnectionProfilePort profiles,
  required SourcePrivacyAuthority privacy,
  required AuthorizeSqliteSnapshot authorize,
}) => NativeSqliteSnapshotSource(
  profiles: profiles,
  authorize: (generation, table, projection, context) async {
    final stamp = await privacy.resolveCurrent(generation, context);
    context.checkActive();
    if (stamp == null ||
        stamp.generation != generation ||
        !await authorize(generation, table, projection, context))
      return false;
    final materialization = await privacy.authorizeMaterialization(
      stamp,
      context,
    );
    context.checkActive();
    return materialization.state == SourcePrivacyAuthorizationState.granted;
  },
);
