import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'api_authenticated_executor.dart';
import 'api_request_policy.dart';
import 'project_api_route_policy.dart';

typedef ResolveApiPrivacy = Future<SourcePrivacyStamp?> Function(
  SourceGenerationStamp generation,
  OperationContext context,
);

typedef AuthorizeApiCredential = Future<bool> Function(
  CredentialReference credential,
  SourceGenerationStamp generation,
  OperationContext context,
);

/// Re-resolves the stored profile, authorized route, credential owner and
/// privacy evidence every time data is transported or published.
final class ProjectApiExecutionAuthority implements ApiExecutionAuthorityPort {
  const ProjectApiExecutionAuthority({
    required this.policies,
    required this.resolvePrivacy,
    required this.authorizeCredential,
  });

  final ProjectApiRouteRepository policies;
  final ResolveApiPrivacy resolvePrivacy;
  final AuthorizeApiCredential authorizeCredential;

  @override
  Future<ApiExecutionAuthority> authorize(
    String profileId,
    String alias,
    OperationContext context,
  ) async {
    final authority = await _read(profileId, context);
    if (authority.alias != alias) {
      throw const ApiExecutionException('authority_scope_mismatch');
    }
    return authority;
  }

  Future<ApiExecutionAuthority> _read(
    String profileId,
    OperationContext context,
  ) async {
    context.checkActive();
    final policy = await policies.readCurrent(profileId, context);
    final principal = context.principalId;
    final role = context.roleId;
    if (policy == null ||
        principal == null ||
        role == null ||
        !policy.readers.contains((principal: principal, role: role))) {
      throw const ApiExecutionException('authority_scope_mismatch');
    }
    final stamp = policy.generation;
    final profile = await policies.profiles.getById(profileId, context);
    final credential = profile?.credential;
    if (!matchesApiProfile(profile, stamp) ||
        credential == null ||
        credential.providerId != profile!.providerId ||
        credential.id.isEmpty ||
        !await authorizeCredential(credential, stamp, context)) {
      throw const ApiExecutionException('credential_authority_denied');
    }
    policy.validate(profile.endpoint);
    final privacy = await resolvePrivacy(stamp, context);
    final currentPolicy = await policies.read(stamp, context);
    final currentProfile = await policies.profiles.getById(profileId, context);
    context.checkActive();
    if (privacy == null ||
        privacy.generation != stamp ||
        !matchesApiProfile(currentProfile, stamp) ||
        currentProfile?.credential?.id != credential.id ||
        !_sameRoutes(currentPolicy?.routes, policy.routes) ||
        currentPolicy?.revision != policy.revision ||
        currentPolicy?.alias != policy.alias ||
        !(currentPolicy?.readers.contains((principal: principal, role: role)) ??
            false)) {
      throw const ApiExecutionException('authority_changed');
    }
    return ApiExecutionAuthority(
      profileId: profileId,
      providerId: profile.providerId,
      generation: stamp,
      credential: credential,
      baseUri: profile.endpoint,
      policyRevision: policy.revision,
      alias: policy.alias,
      approvedRoutes: policy.routes,
      privacy: privacy,
    );
  }

  @override
  Future<void> validateCurrent(
    ApiExecutionAuthority expected,
    OperationContext context,
  ) async {
    final current = await _read(expected.profileId, context);
    if (expected.generation != current.generation ||
        expected.credential.id != current.credential.id ||
        expected.credential.providerId != current.credential.providerId ||
        expected.policyRevision != current.policyRevision ||
        expected.baseUri != current.baseUri ||
        expected.alias != current.alias ||
        !_sameRoutes(expected.approvedRoutes, current.approvedRoutes) ||
        !_samePrivacy(expected.privacy, current.privacy)) {
      throw const ApiExecutionException('authority_changed');
    }
  }

  Future<bool> permitsTransport(
    CredentialReference credential,
    SourceGenerationStamp generation,
    Uri target,
    OperationContext context,
  ) async {
    final current = await _read(generation.profileId, context);
    if (current.generation != generation ||
        current.credential.id != credential.id ||
        current.credential.providerId != credential.providerId ||
        !isContainedApiPath(current.baseUri, target))
      return false;
    final requestQuery = target.queryParametersAll;
    final limit = requestQuery['limit'];
    final cursor = requestQuery['cursor'];
    if (requestQuery.keys.any((key) => key != 'limit' && key != 'cursor') ||
        limit == null ||
        limit.length != 1 ||
        (cursor != null && cursor.length != 1))
      return false;
    final pageSize = int.tryParse(limit.single);
    if (pageSize == null || pageSize < 1 || pageSize > maxApiPageSize)
      return false;
    final alias = current.alias!;
    final routes = current.approvedRoutes!;
    for (final route in routes.keys) {
      final configured = validateApiRequest(
        ApiRouteRequest(
          alias: alias,
          routeId: route,
          pageSize: pageSize,
          pageToken: cursor?.single,
        ),
        aliases: {alias: current.baseUri},
        routePaths: {alias: routes},
      );
      if (configured.path == target.path && configured.query == target.query) {
        return true;
      }
    }
    return false;
  }

  static bool _sameRoutes(
    Map<String, String>? left,
    Map<String, String>? right,
  ) =>
      left != null &&
      right != null &&
      left.length == right.length &&
      left.entries.every((entry) => right[entry.key] == entry.value);

  static bool _samePrivacy(
    SourcePrivacyStamp? left,
    SourcePrivacyStamp? right,
  ) =>
      left != null &&
      right != null &&
      left.generation == right.generation &&
      left.label == right.label &&
      left.labelRevision == right.labelRevision &&
      left.policyRevision == right.policyRevision &&
      left.purposeId == right.purposeId &&
      left.audienceId == right.audienceId &&
      left.evidenceId == right.evidenceId;
}
