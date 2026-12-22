import 'package:dashboard_connector_web_api/web_api.dart';
import 'package:dashboard_security_engine/security_engine.dart';

/// Composes a durable Web/API source with the same project privacy authority
/// as other authenticated W02 sources.
({ProjectApiRouteRepository policies, ProjectPaginatedApiSource source})
composeProjectApiSources({
  required StoragePort storage,
  required ConnectionProfilePort profiles,
  required CredentialVaultPort vault,
  required SourcePrivacyAuthority privacy,
  required AuthorizeApiPolicyWrite authorizePolicyWrite,
  required AuthorizeApiCredential authorizeCredential,
}) {
  final policies = ProjectApiRouteRepository(
    storage: storage,
    profiles: profiles,
    authorizeWrite: authorizePolicyWrite,
  );
  final authority = ProjectApiExecutionAuthority(
    policies: policies,
    resolvePrivacy: privacy.resolveCurrent,
    authorizeCredential: authorizeCredential,
  );
  return (
    policies: policies,
    source: ProjectPaginatedApiSource(authority: authority, vault: vault),
  );
}
