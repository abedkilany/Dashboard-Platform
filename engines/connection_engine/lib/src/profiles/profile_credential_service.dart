import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'connection_profile_rules.dart';
import 'profile_lifecycle_service.dart';

/// Coordinates F005 vault writes and reconnects through opaque profile refs.
/// No credential bytes enter a profile, project DTO, error message, or log.
final class ProfileCredentialService {
  const ProfileCredentialService({
    required this.profileLifecycle,
    required this.vault,
    required this.connector,
  });

  final ProfileLifecycleService profileLifecycle;
  final CredentialVaultPort vault;
  final ConnectorPort connector;

  Future<EngineResult<ConnectionProfile>> createWithCredential(
    ConnectionProfileDraft draft,
    SecretMaterial secret,
    OperationContext context, {
    Iterable<ConnectionParameterSpec> parameterSpecs = const [],
  }) async {
    CredentialReference? reference;
    try {
      context.checkActive();
      if (context.projectId == null || context.projectId != draft.projectId) {
        throw const ProfileProjectScopeException();
      }
      final currentVault = vault;
      reference = currentVault is ProviderCredentialVaultPort
          ? await currentVault.putForProvider(
              draft.providerId, draft.id, secret, context,
            )
          : await currentVault.put(draft.id, secret, context);
      if (reference.providerId != draft.providerId) {
        throw const ProfilePersistenceInvariantException();
      }
      final profile = await profileLifecycle.create(
        draft.withCredential(reference),
        context,
        parameterSpecs: parameterSpecs,
      );
      if (profile.id != draft.id ||
          profile.projectId != draft.projectId ||
          profile.credential?.id != reference.id) {
        throw const ProfilePersistenceInvariantException();
      }
      await vault.confirmAttachment(reference, draft.id, context);
      return EngineResult<ConnectionProfile>.success(profile);
    } on ProfileValidationException {
      if (await _rollback(reference, draft.id, context)) {
        return const EngineResult<ConnectionProfile>.failure(
          EngineFailure(
            code: 'credential_rollback_failed',
            message: 'Profile validation failed and vault cleanup also failed; review vault state.',
          ),
        );
      }
      return const EngineResult<ConnectionProfile>.failure(
        EngineFailure(
          code: 'profile_invalid',
          message: 'Review the connection profile fields.',
        ),
      );
    } on ProfileProjectScopeException {
      return const EngineResult<ConnectionProfile>.failure(
        EngineFailure(
          code: 'project_scope_required',
          message: 'Select the owning project before saving a connection.',
        ),
      );
    } on Object catch (error) {
      final cleanupFailed = await _rollback(reference, draft.id, context);
      if (cleanupFailed) {
        return const EngineResult<ConnectionProfile>.failure(
          EngineFailure(
            code: 'credential_rollback_failed',
            message: 'Profile save failed and vault cleanup also failed; review vault state.',
          ),
        );
      }
      return EngineResult<ConnectionProfile>.failure(
        EngineFailure(
          code: reference == null
              ? 'vault_write_outcome_unknown'
              : 'profile_save_failed',
          message: reference == null
              ? 'Vault write outcome is unknown (${error.runtimeType}); review vault state.'
              : 'Connection profile could not be saved (${error.runtimeType}).',
          retryable: true,
        ),
      );
    } finally {
      secret.dispose();
    }
  }

  Future<EngineResult<SessionRef>> reconnect(
    String profileId,
    OperationContext context,
  ) async {
    SecretMaterial? secret;
    try {
      context.checkActive();
      final projectId = context.projectId;
      if (projectId == null) {
        return const EngineResult<SessionRef>.failure(
          EngineFailure(
            code: 'project_scope_required',
            message: 'Select a project before reconnecting.',
          ),
        );
      }
      final profile = await profileLifecycle.profiles.getById(
        profileId,
        context,
      );
      if (profile == null || profile.projectId != projectId) {
        return const EngineResult<SessionRef>.failure(
          EngineFailure(
            code: 'profile_not_found',
            message: 'Connection profile was not found.',
          ),
        );
      }
      final reference = profile.credential;
      if (reference == null) {
        return const EngineResult<SessionRef>.failure(
          EngineFailure(
            code: 'credential_required',
            message: 'Credentials are required to reconnect.',
          ),
        );
      }
      if (reference.providerId != profile.providerId) {
        return const EngineResult<SessionRef>.failure(
          EngineFailure(
            code: 'credential_provider_mismatch',
            message: 'Saved credentials do not match this connection provider.',
          ),
        );
      }
      secret = await vault.read(reference, context);
      if (secret == null) {
        return const EngineResult<SessionRef>.failure(
          EngineFailure(
            code: 'credential_unavailable',
            message: 'Saved credentials are unavailable; enter them again.',
          ),
        );
      }
      if (!await _isCurrent(profile, context)) {
        return _staleSession();
      }
      final result = await connector.connect(profile, secret, context);
      if (result is EngineSuccess<SessionRef>) {
        try {
          if (await _isCurrent(profile, context)) return result;
        } on Object {
          // A failed/cancelled recheck cannot authorize a session.
        }
        await _closeRejectedSession(result.value, context);
        return _staleSession();
      }
      return result;
    } on Object catch (error) {
      return EngineResult<SessionRef>.failure(
        EngineFailure(
          code: 'reconnect_failed',
          message: 'Connection could not be restored (${error.runtimeType}).',
          retryable: true,
        ),
      );
    } finally {
      secret?.dispose();
    }
  }

  Future<bool> _isCurrent(
    ConnectionProfile expected,
    OperationContext context,
  ) async {
    context.checkActive();
    final current = await profileLifecycle.profiles.getById(
      expected.id,
      context,
    );
    context.checkActive();
    return current != null &&
        current.projectId == expected.projectId &&
        isValidProfileIncarnationId(expected.incarnationId) &&
        current.incarnationId == expected.incarnationId &&
        current.revision == expected.revision &&
        current.providerId == expected.providerId &&
        current.credential?.id == expected.credential?.id &&
        current.credential?.providerId == expected.credential?.providerId;
  }

  EngineResult<SessionRef> _staleSession() =>
      const EngineResult<SessionRef>.failure(
        EngineFailure(
          code: 'source_generation_changed',
          message: 'Connection profile changed; reconnect again.',
          retryable: true,
        ),
      );

  Future<void> _closeRejectedSession(
    SessionRef session,
    OperationContext context,
  ) async {
    final cleanup = OperationContext(
      correlationId: context.correlationId,
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(seconds: 5)),
      projectId: context.projectId,
      principalId: context.principalId,
      roleId: context.roleId,
      sourceScope: context.sourceScope,
    );
    try {
      await connector
          .close(session, cleanup)
          .timeout(const Duration(seconds: 5));
    } on Object {
      // Never return the rejected session. Provider cleanup is best effort;
      // D02/D03 must also enforce session expiry and generation checks.
    }
  }

  Future<bool> _rollback(
    CredentialReference? reference,
    String profileId,
    OperationContext context,
  ) async {
    if (reference == null) return false;
    try {
      await vault.rollbackUnattached(reference, profileId, context);
      return false;
    } on Object {
      return true;
    }
  }
}

final class ProfilePersistenceInvariantException implements Exception {
  const ProfilePersistenceInvariantException();
}
