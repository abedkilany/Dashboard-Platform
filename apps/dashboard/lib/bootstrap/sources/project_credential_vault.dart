import 'package:dashboard_security_engine/security_engine.dart';

/// Routes opaque references to separate provider-owned protected namespaces.
/// Each adapter retains its own pending attachment receipts and owner checks.
final class ProjectCredentialVault implements ProviderCredentialVaultPort {
  ProjectCredentialVault({
    required this.profiles,
    required Map<String, CredentialVaultPort> providers,
  }) : _providers = Map.unmodifiable(providers);

  factory ProjectCredentialVault.protected({
    required ConnectionProfilePort profiles,
    required SecureSecretStore store,
    required CredentialOwnerResolver owners,
    required SourceInvalidationPort invalidator,
  }) => ProjectCredentialVault(
    profiles: profiles,
    providers: {
      for (final provider in const [
        'sql_server', 'postgresql', 'mysql', 'mariadb', 'oracle', 'web_api',
      ])
        provider: CredentialVaultAdapter(
          store: store,
          providerId: provider,
          ownerResolver: owners,
          invalidator: invalidator,
        ),
    },
  );

  final ConnectionProfilePort profiles;
  final Map<String, CredentialVaultPort> _providers;

  CredentialVaultPort forProvider(String providerId) =>
      _providers[providerId] ?? (throw const CredentialVaultInputException());

  @override
  Future<CredentialReference> put(
    String profileId,
    SecretMaterial secret,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final profile = await profiles.getById(profileId, context);
      context.checkActive();
      if (profile != null && profile.projectId != context.projectId) {
        throw const CredentialVaultInputException();
      }
      // A credential write for a new profile needs explicit provider
      // routing; ProfileCredentialService supplies the draft provider.
      if (profile == null) throw const CredentialVaultInputException();
      return await forProvider(profile.providerId).put(profileId, secret, context);
    } finally {
      if (!secret.isDisposed) secret.dispose();
    }
  }

  @override
  Future<CredentialReference> putForProvider(
    String providerId, String profileId, SecretMaterial secret,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final profile = await profiles.getById(profileId, context);
      context.checkActive();
      if (profile != null && (profile.projectId != context.projectId ||
          profile.providerId != providerId)) {
        throw const CredentialVaultInputException();
      }
      return await forProvider(providerId).put(profileId, secret, context);
    } finally {
      if (!secret.isDisposed) secret.dispose();
    }
  }

  @override
  Future<SecretMaterial?> read(
    CredentialReference reference, OperationContext context,
  ) async => forProvider(reference.providerId).read(reference, context);

  @override
  Future<void> delete(
    CredentialReference reference, OperationContext context,
  ) async => forProvider(reference.providerId).delete(reference, context);

  @override
  Future<void> confirmAttachment(
    CredentialReference reference, String profileId, OperationContext context,
  ) async => forProvider(reference.providerId).confirmAttachment(
    reference, profileId, context,
  );

  @override
  Future<void> rollbackUnattached(
    CredentialReference reference, String profileId, OperationContext context,
  ) async => forProvider(reference.providerId).rollbackUnattached(
    reference, profileId, context,
  );
}
