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
}
