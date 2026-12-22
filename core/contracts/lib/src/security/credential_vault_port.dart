import '../operation/operation_context.dart';
import 'credential_reference.dart';

abstract interface class CredentialVaultPort {
  Future<CredentialReference> put(
    String profileId,
    SecretMaterial secret,
    OperationContext context,
  );
  Future<SecretMaterial?> read(
    CredentialReference reference,
    OperationContext context,
  );
  Future<void> delete(CredentialReference reference, OperationContext context);

  /// Finalizes the write receipt after its reference is persisted on its
  /// project-scoped profile.
  Future<void> confirmAttachment(
    CredentialReference reference,
    String profileId,
    OperationContext context,
  );

  /// Removes only a credential written for this profile in the current scoped
  /// operation and proven to have no persisted profile owners.
  Future<void> rollbackUnattached(
    CredentialReference reference,
    String profileId,
    OperationContext context,
  );
}

/// Optional explicit provider dispatch for project-level vaults. Creation
/// happens before a profile exists, so the provider must come from its draft.
abstract interface class ProviderCredentialVaultPort
    implements CredentialVaultPort {
  Future<CredentialReference> putForProvider(
    String providerId,
    String profileId,
    SecretMaterial secret,
    OperationContext context,
  );
}
