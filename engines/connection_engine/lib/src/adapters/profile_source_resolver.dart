import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Stable, non-secret identity resolved for one project-scoped source profile.
final class ResolvedSourceProfile {
  const ResolvedSourceProfile({
    required this.projectId,
    required this.profileId,
    required this.providerId,
    required this.incarnationId,
    required this.profileRevision,
    required this.credential,
  });

  final String projectId;
  final String profileId;
  final String providerId;
  final String incarnationId;
  final int profileRevision;
  final CredentialReference? credential;

  @override
  String toString() =>
      'ResolvedSourceProfile(provider: $providerId, revision: $profileRevision)';
}

/// Safe failure codes do not embed profile IDs or credential references.
final class SourceProfileResolutionException implements Exception {
  const SourceProfileResolutionException(this.code);
  final String code;
  @override
  String toString() => 'SourceProfileResolutionException($code)';
}

/// Resolves distinct project-owned profiles from the authoritative profile port.
/// This does not open provider connections or materialize credential bytes.
final class ProfileSourceResolver {
  const ProfileSourceResolver({
    required ConnectionProfilePort profiles,
    required Set<String> credentialRequiredProviders,
    required Set<String> supportedProviders,
  }) : _profiles = profiles,
       _credentialRequiredProviders = credentialRequiredProviders,
       _supportedProviders = supportedProviders;

  final ConnectionProfilePort _profiles;
  final Set<String> _credentialRequiredProviders;
  final Set<String> _supportedProviders;

  Future<List<ResolvedSourceProfile>> resolve(
    List<String> profileIds,
    OperationContext context,
  ) async {
    final projectId = context.projectId;
    if (projectId == null || projectId.isEmpty) {
      throw const SourceProfileResolutionException('project_scope_required');
    }
    if (profileIds.toSet().length != profileIds.length ||
        profileIds.any((id) => id.isEmpty)) {
      throw const SourceProfileResolutionException(
        'duplicate_or_invalid_profile_id',
      );
    }
    final resolved = <ResolvedSourceProfile>[];
    for (final id in profileIds) {
      context.checkActive();
      final profile = await _profiles.getById(id, context);
      context.checkActive();
      if (profile == null) {
        throw const SourceProfileResolutionException('profile_not_found');
      }
      if (profile.id != id || profile.projectId != projectId) {
        throw const SourceProfileResolutionException('profile_scope_mismatch');
      }
      if (!isValidProfileIncarnationId(profile.incarnationId) ||
          profile.revision < 1 ||
          profile.providerId.isEmpty) {
        throw const SourceProfileResolutionException(
          'profile_identity_invalid',
        );
      }
      if (!_supportedProviders.contains(profile.providerId)) {
        throw const SourceProfileResolutionException('provider_unsupported');
      }
      final credential = profile.credential;
      if (_credentialRequiredProviders.contains(profile.providerId) &&
          credential == null) {
        throw const SourceProfileResolutionException('credential_required');
      }
      if (credential != null && credential.providerId != profile.providerId) {
        throw const SourceProfileResolutionException(
          'credential_provider_mismatch',
        );
      }
      resolved.add(
        ResolvedSourceProfile(
          projectId: projectId,
          profileId: profile.id,
          providerId: profile.providerId,
          incarnationId: profile.incarnationId,
          profileRevision: profile.revision,
          credential: credential,
        ),
      );
    }
    return List<ResolvedSourceProfile>.unmodifiable(resolved);
  }

  /// Rechecks the authoritative generation immediately before provider I/O.
  /// This closes the resolve/connect gap, including delete/recreate ABA.
  Future<void> validateCurrent(
    ResolvedSourceProfile expected,
    OperationContext context,
  ) async {
    context.checkActive();
    if (context.projectId != expected.projectId || expected.profileId.isEmpty) {
      throw const SourceProfileResolutionException('profile_scope_mismatch');
    }
    final current = await _profiles.getById(expected.profileId, context);
    context.checkActive();
    if (current == null ||
        current.projectId != expected.projectId ||
        current.id != expected.profileId ||
        current.providerId != expected.providerId ||
        current.incarnationId != expected.incarnationId ||
        current.revision != expected.profileRevision ||
        current.credential?.id != expected.credential?.id ||
        current.credential?.providerId != expected.credential?.providerId) {
      throw const SourceProfileResolutionException(
        'profile_generation_changed',
      );
    }
  }
}
