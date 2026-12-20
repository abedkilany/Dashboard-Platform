import 'package:dashboard_connector_sqlite/sqlite.dart';
import 'package:dashboard_connector_web_api/web_api.dart';
import 'package:dashboard_security_engine/security_engine.dart';

import '../project_api_sources.dart';
import '../project_relational_source.dart';
import '../project_sqlite_source.dart';

/// Real source adapters composed from the authenticated host's storage,
/// identity, protected credential, privacy, and operation grant services.
///
/// Query routing remains explicit at the caller: this bundle does not select a
/// source from caller-provided text or turn a multi-source plan into a single
/// provider request.
final class ProjectSourceBundle {
  const ProjectSourceBundle({
    required this.relational,
    required this.apiRoutes,
    required this.api,
    required this.sqlite,
  });

  final ProjectRelationalSource relational;
  final ProjectApiRouteRepository apiRoutes;
  final ProjectPaginatedApiSource api;
  final NativeSqliteSnapshotSource sqlite;

  factory ProjectSourceBundle.compose({
    required StoragePort storage,
    required ConnectionProfilePort profiles,
    required CredentialVaultPort vault,
    required SourcePrivacyAuthority privacy,
    required AuthorizeRelationalSnapshot authorizeRelationalSnapshot,
    required AuthorizeRelationalCatalog authorizeRelationalCatalog,
    required String relationalHostExecutablePath,
    required AuthorizeApiPolicyWrite authorizeApiPolicyWrite,
    required AuthorizeApiCredential authorizeApiCredential,
    required AuthorizeSqliteSnapshot authorizeSqliteSnapshot,
  }) {
    final apiSources = composeProjectApiSources(
      storage: storage,
      profiles: profiles,
      vault: vault,
      privacy: privacy,
      authorizePolicyWrite: authorizeApiPolicyWrite,
      authorizeCredential: authorizeApiCredential,
    );
    return ProjectSourceBundle(
      relational: ProjectRelationalSource(
        profiles: profiles,
        vault: vault,
        privacy: privacy,
        authorize: authorizeRelationalSnapshot,
        authorizeCatalog: authorizeRelationalCatalog,
        relationalHostExecutablePath: relationalHostExecutablePath,
      ),
      apiRoutes: apiSources.policies,
      api: apiSources.source,
      sqlite: composeProjectSqliteSource(
        profiles: profiles,
        privacy: privacy,
        authorize: authorizeSqliteSnapshot,
      ),
    );
  }
}
