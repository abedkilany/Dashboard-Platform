import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'api_authenticated_executor.dart';
import 'api_request_policy.dart';

typedef ApiPolicySubject = ({String principal, String role});
typedef AuthorizeApiPolicyWrite = Future<bool> Function(
  SourceGenerationStamp generation,
  OperationContext context,
);

final class ProjectApiRoutePolicy {
  ProjectApiRoutePolicy({
    required this.generation,
    required this.revision,
    required this.alias,
    required Map<String, String> routes,
    required Iterable<ApiPolicySubject> readers,
  }) : routes = Map.unmodifiable(routes),
       readers = Set.unmodifiable(readers);

  final SourceGenerationStamp generation;
  final int revision;
  final String alias;
  final Map<String, String> routes;
  final Set<ApiPolicySubject> readers;

  void validate(Uri endpoint) {
    validateResolvedGeneration(generation);
    if (revision < 1 ||
        routes.isEmpty ||
        routes.length > 100 ||
        readers.length > 100 ||
        readers.any(
          (reader) => !_validId(reader.principal) || !_validId(reader.role),
        )) {
      throw const ApiExecutionException('policy_invalid');
    }
    for (final route in routes.entries) {
      if (route.value.length > 512) {
        throw const ApiExecutionException('policy_invalid');
      }
      validateApiRequest(
        ApiRouteRequest(alias: alias, routeId: route.key),
        aliases: {alias: endpoint},
        routePaths: {alias: routes},
      );
    }
  }

  static bool _validId(String value) =>
      value.isNotEmpty && value.length <= 256 && !value.contains('\u0000');
}

/// Project-persisted route allowlists with a compare-and-swap write gate.
final class ProjectApiRouteRepository {
  const ProjectApiRouteRepository({
    required this.storage,
    required this.profiles,
    required this.authorizeWrite,
  });

  static const _key = 'connection.webApiRoutes.v1';
  final StoragePort storage;
  final ConnectionProfilePort profiles;
  final AuthorizeApiPolicyWrite authorizeWrite;

  Future<ProjectApiRoutePolicy?> read(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    _requireScope(generation, context);
    final policy = await readCurrent(generation.profileId, context);
    return policy?.generation == generation ? policy : null;
  }

  Future<ProjectApiRoutePolicy?> readCurrent(
    String profileId,
    OperationContext context,
  ) async {
    context.checkActive();
    final projectId = context.projectId;
    if (projectId == null || projectId.isEmpty) return null;
    final project = await storage.readProject(projectId, context);
    context.checkActive();
    if (project == null || project.id != projectId) return null;
    final raw = _policies(project)[profileId];
    if (raw == null) return null;
    final policy = _decode(project.id, profileId, raw);
    _requireScope(policy.generation, context);
    return policy;
  }

  Future<void> save({
    required ProjectApiRoutePolicy policy,
    required int expectedProjectRevision,
    required int? expectedPolicyRevision,
    required OperationContext context,
  }) async {
    final generation = policy.generation;
    _requireScope(generation, context);
    final profile = await profiles.getById(generation.profileId, context);
    if (!matchesApiProfile(profile, generation) ||
        !await authorizeWrite(generation, context) ||
        policy.revision != (expectedPolicyRevision ?? 0) + 1) {
      throw const ApiExecutionException('policy_write_denied');
    }
    policy.validate(profile!.endpoint);
    final project = await storage.readProject(generation.projectId, context);
    context.checkActive();
    if (project == null ||
        project.id != generation.projectId ||
        project.revision != expectedProjectRevision) {
      throw const ApiExecutionException('policy_revision_changed');
    }
    final policies = _policies(project);
    final existing = policies[generation.profileId];
    final existingRevision = existing == null
        ? null
        : _decode(project.id, generation.profileId, existing).revision;
    if (existingRevision != expectedPolicyRevision ||
        (existing == null && policies.length >= 100)) {
      throw const ApiExecutionException('policy_revision_changed');
    }
    policies[generation.profileId] = {
      'incarnation': generation.incarnationId,
      'profileRevision': generation.profileRevision,
      'sourceId': generation.sourceId,
      'revision': policy.revision,
      'alias': policy.alias,
      'routes': policy.routes,
      'readers': [
        for (final reader in policy.readers)
          {'principal': reader.principal, 'role': reader.role},
      ],
    };
    if (!await authorizeWrite(generation, context) ||
        !matchesApiProfile(
          await profiles.getById(generation.profileId, context),
          generation,
        )) {
      throw const ApiExecutionException('policy_write_denied');
    }
    context.checkActive();
    await storage.saveProject(
      ProjectWrite(
        id: project.id,
        name: project.name,
        schemaVersion: project.schemaVersion,
        expectedRevision: project.revision,
        modelRevision: project.modelRevision,
        refs: project.refs,
        data: {...project.data, _key: policies},
      ),
      context,
    );
  }

  static void _requireScope(
    SourceGenerationStamp generation,
    OperationContext context,
  ) {
    validateResolvedGeneration(generation);
    if (context.projectId != generation.projectId ||
        !context.sourceScope.contains(generation.sourceId) ||
        context.principalId?.isNotEmpty != true ||
        context.roleId?.isNotEmpty != true) {
      throw const ApiExecutionException('policy_scope_denied');
    }
  }

  static Map<String, Object?> _policies(ProjectDocument project) {
    final raw = project.data[_key];
    if (project.schemaVersion != 1 ||
        (raw != null && (raw is! Map<String, Object?> || raw.length > 100))) {
      throw const ApiExecutionException('policy_invalid');
    }
    return Map.of(raw as Map<String, Object?>? ?? const {});
  }

  static ProjectApiRoutePolicy _decode(
    String projectId,
    String profileId,
    Object? raw,
  ) {
    if (raw
        case {
          'incarnation': final String incarnation,
          'profileRevision': final int profileRevision,
          'sourceId': final String sourceId,
          'revision': final int revision,
          'alias': final String alias,
          'routes': final Map<String, Object?> routes,
          'readers': final List<Object?> readers,
        }
        when routes.length <= 100 && readers.length <= 100) {
      return ProjectApiRoutePolicy(
        generation: SourceGenerationStamp(
          projectId: projectId,
          profileId: profileId,
          incarnationId: incarnation,
          profileRevision: profileRevision,
          sourceId: sourceId,
        ),
        revision: revision,
        alias: alias,
        routes: routes.cast<String, String>(),
        readers: readers.map(
          (reader) => switch (reader) {
            {'principal': final String principal, 'role': final String role} =>
              (principal: principal, role: role),
            _ => throw const ApiExecutionException('policy_invalid'),
          },
        ),
      );
    }
    throw const ApiExecutionException('policy_invalid');
  }
}

bool matchesApiProfile(
  ConnectionProfile? profile,
  SourceGenerationStamp stamp,
) =>
    profile != null &&
    profile.providerId == 'web_api' &&
    profile.projectId == stamp.projectId &&
    profile.id == stamp.profileId &&
    profile.incarnationId == stamp.incarnationId &&
    profile.revision == stamp.profileRevision;
