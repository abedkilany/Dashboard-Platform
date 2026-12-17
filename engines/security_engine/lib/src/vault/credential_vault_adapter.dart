import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'secure_secret_store.dart';

/// Implements the public vault port over a platform protected key store.
///
/// A vault instance is scoped to one provider identifier. References from any
/// other provider are rejected before touching the underlying store.
final class CredentialVaultAdapter implements CredentialVaultPort {
  CredentialVaultAdapter({
    required SecureSecretStore store,
    required String providerId,
    required CredentialRevocationHandler revocationHandler,
    Random? random,
  }) : _store = store,
       _providerId = _validateProviderId(providerId),
       _revocationHandler = revocationHandler,
       _random = random ?? Random.secure();

  static const _keyPrefix = 'dashboard.credentials.v1';
  final SecureSecretStore _store;
  final String _providerId;
  final CredentialRevocationHandler _revocationHandler;
  final Random _random;

  @override
  Future<CredentialReference> put(
    String profileId,
    SecretMaterial secret,
    OperationContext context,
  ) async {
    List<int>? bytes;
    CredentialReference? reference;
    var stored = false;
    try {
      _checkContext(context);
      if (profileId.trim().isEmpty) {
        throw const CredentialVaultInputException();
      }
      reference = CredentialReference(id: _newId(), providerId: _providerId);
      bytes = secret.exposeForVault();
      _checkContext(context);
      await _store.write(_key(reference), base64Encode(bytes));
      stored = true;
      _checkContext(context);
      return reference;
    } on OperationCancelled {
      if (stored) await _deleteAfterInterruptedWrite(reference!);
      rethrow;
    } on OperationDeadlineExceeded {
      if (stored) await _deleteAfterInterruptedWrite(reference!);
      rethrow;
    } on CredentialVaultInputException {
      rethrow;
    } catch (_) {
      throw CredentialVaultStorageException(context.correlationId);
    } finally {
      if (bytes != null) bytes.fillRange(0, bytes.length, 0);
      secret.dispose();
    }
  }

  @override
  Future<SecretMaterial?> read(
    CredentialReference reference,
    OperationContext context,
  ) async {
    _checkContext(context);
    _validateReference(reference);
    try {
      final encoded = await _store.read(_key(reference));
      _checkContext(context);
      if (encoded == null) return null;
      final bytes = base64Decode(encoded);
      try {
        return SecretMaterial(bytes);
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on CredentialVaultInputException {
      rethrow;
    } catch (_) {
      throw CredentialVaultStorageException(context.correlationId);
    }
  }

  @override
  Future<void> delete(
    CredentialReference reference,
    OperationContext context,
  ) async {
    _checkContext(context);
    _validateReference(reference);
    try {
      // Revoke sessions and scoped data before removing the credential. This
      // ordering keeps cancellation during deletion from leaving a live session
      // or cache after the stored secret has been cleared.
      await _revocationHandler.invalidate(reference, context);
      _checkContext(context);
      await _store.delete(_key(reference));
      _checkContext(context);
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on CredentialVaultInputException {
      rethrow;
    } catch (_) {
      throw CredentialVaultStorageException(context.correlationId);
    }
  }

  void _checkContext(OperationContext context) => context.checkActive();

  void _validateReference(CredentialReference reference) {
    if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(reference.id) ||
        reference.providerId != _providerId) {
      throw const CredentialVaultInputException();
    }
  }

  String _key(CredentialReference reference) =>
      '$_keyPrefix.$_providerId.${reference.id}';

  Future<void> _deleteAfterInterruptedWrite(
    CredentialReference reference,
  ) async {
    try {
      await _store.delete(_key(reference));
    } catch (_) {
      // Preserve the cancellation/deadline signal and avoid exposing backend
      // errors that could contain sensitive data. The backend must also expire
      // orphaned credentials through its OS-managed lifecycle policy.
    }
  }

  String _newId() {
    final bytes = List<int>.generate(24, (_) => _random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static String _validateProviderId(String value) {
    if (value.isEmpty || !RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(value)) {
      throw ArgumentError.value(value, 'providerId');
    }
    return value;
  }
}

/// Invalidates active sessions and scoped caches after a credential is cleared.
abstract interface class CredentialRevocationHandler {
  Future<void> invalidate(
    CredentialReference reference,
    OperationContext context,
  );
}

/// Safe error for malformed references and invalid input.
final class CredentialVaultInputException implements Exception {
  const CredentialVaultInputException();
  @override
  String toString() => 'Invalid credential vault input';
}

/// Safe storage error; intentionally excludes backend exception details.
final class CredentialVaultStorageException implements Exception {
  const CredentialVaultStorageException(this.correlationId);
  final String correlationId;
  @override
  String toString() => 'Credential vault storage failed ($correlationId)';
}
