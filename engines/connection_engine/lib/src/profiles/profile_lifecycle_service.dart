import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'connection_profile_rules.dart';
import 'profile_replacement.dart';

/// Coordinates profile validation/persistence and mandatory source invalidation.
final class ProfileLifecycleService {
  const ProfileLifecycleService({
    required this.profiles,
    required this.invalidator,
  });

  final ConnectionProfilePort profiles;
  final SourceInvalidationPort invalidator;

  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context, {
    Iterable<ConnectionParameterSpec> parameterSpecs = const [],
  }) async {
    context.checkActive();
    _requireProjectScope(draft.projectId, context);
    final existing = await profiles.list(context);
    final issues = validateConnectionProfile(
      draft,
      existingNames: existing
          .where((profile) => profile.projectId == draft.projectId)
          .map((profile) => profile.name),
      parameterSpecs: parameterSpecs,
    );
    if (issues.isNotEmpty) throw ProfileValidationException(issues);
    return profiles.create(draft, context);
  }

  Future<ConnectionProfile> replace(
    ConnectionProfileDraft draft,
    String expectedIncarnationId,
    int expectedRevision,
    OperationContext context, {
    Iterable<ConnectionParameterSpec> parameterSpecs = const [],
  }) async {
    context.checkActive();
    _requireProjectScope(draft.projectId, context);
    final existing = await profiles.getById(draft.id, context);
    if (existing == null) throw const ProfileNotFoundException();
    if (existing.projectId != draft.projectId) {
      throw const ProfileNotFoundException();
    }
    if (!isValidProfileIncarnationId(expectedIncarnationId) ||
        existing.incarnationId != expectedIncarnationId ||
        existing.revision != expectedRevision) {
      throw const ProfileGenerationConflictException();
    }
    final names = await profiles.list(context);
    final issues = validateConnectionProfile(
      draft,
      existingNames: names
          .where(
            (profile) =>
                profile.projectId == draft.projectId && profile.id != draft.id,
          )
          .map((profile) => profile.name),
      parameterSpecs: parameterSpecs,
    );
    if (issues.isNotEmpty) throw ProfileValidationException(issues);
    final updated = await profiles.replace(
      ConnectionProfile(
        id: draft.id,
        incarnationId: expectedIncarnationId,
        projectId: draft.projectId,
        name: draft.name,
        providerId: draft.providerId,
        endpoint: draft.endpoint,
        database: draft.database,
        credential: draft.credential ?? existing.credential,
        parameters: draft.parameters,
        revision: expectedRevision + 1,
      ),
      expectedRevision,
      context,
    );
    final change = ProfileReplacement(previous: existing, current: updated);
    if (change.requiresInvalidation) {
      try {
        await invalidator.invalidate(change.toRequest(), context);
      } on Object catch (error) {
        throw ProfileInvalidationException(
          updated,
          error.runtimeType.toString(),
        );
      }
    }
    return updated;
  }

  void _requireProjectScope(String projectId, OperationContext context) {
    if (context.projectId == null || context.projectId != projectId) {
      throw const ProfileProjectScopeException();
    }
  }
}

final class ProfileValidationException implements Exception {
  const ProfileValidationException(this.issues);
  final List<ProfileValidationIssue> issues;
}

final class ProfileGenerationConflictException implements Exception {
  const ProfileGenerationConflictException();
  @override
  String toString() => 'Connection profile generation changed; reopen it.';
}

final class ProfileNotFoundException implements Exception {
  const ProfileNotFoundException();
}

final class ProfileProjectScopeException implements Exception {
  const ProfileProjectScopeException();
  @override
  String toString() =>
      'Project scope is required for connection profile access.';
}

/// Indicates the profile was persisted but dependent source state could not be cleared.
final class ProfileInvalidationException implements Exception {
  const ProfileInvalidationException(this.persistedProfile, this.safeCauseType);
  final ConnectionProfile persistedProfile;
  final String safeCauseType;
}
