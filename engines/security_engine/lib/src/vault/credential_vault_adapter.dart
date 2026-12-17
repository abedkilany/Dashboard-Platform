import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'secure_secret_store.dart';

/// Implements the public vault port over a platform protected key store.
///
/// A vault instance is scoped to one provider identifier. Protected keys also
/// include the project identity, so copied references cannot expose or delete
/// another project's secret. Unscoped pre-release v1 keys are never read.
final class CredentialVaultAdapter implements CredentialVaultPort {
  CredentialVaultAdapter({
    required SecureSecretStore store,
    required String providerId,
    required CredentialOwnerResolver ownerResolver,
    required SourceInvalidationPort invalidator,
    Random? random,
  }) : _store = store,
       _providerId = _validateProviderId(providerId),
       _ownerResolver = ownerResolver,
       _revocationHandler = ScopedCredentialRevocationHandler(
         ownerResolver: ownerResolver,
         invalidator: invalidator,
       ),
       _random = random ?? Random.secure();

  static const _keyPrefix = 'dashboard.credentials.v2';
  final SecureSecretStore _store;
  final String _providerId;
  final CredentialOwnerResolver _ownerResolver;
  final ScopedCredentialRevocationHandler _revocationHandler;
  final Random _random;
  final Map<String, _PendingCredentialWrite> _pendingWrites =
      <String, _PendingCredentialWrite>{};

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
      _requireProjectScope(context);
      if (profileId.trim().isEmpty) {
        throw const CredentialVaultInputException();
      }
      reference = CredentialReference(id: _newId(), providerId: _providerId);
      bytes = secret.exposeForVault();
      _checkContext(context);
      await _store.write(_key(reference, context), base64Encode(bytes));
      stored = true;
      _pendingWrites[reference.id] = _PendingCredentialWrite(
        projectId: context.projectId!,
        profileId: profileId,
      );
      _checkContext(context);
      return reference;
    } on OperationCancelled {
      if (stored && await _deleteAfterInterruptedWrite(reference!, context)) {
        _pendingWrites.remove(reference.id);
      }
      rethrow;
    } on OperationDeadlineExceeded {
      if (stored && await _deleteAfterInterruptedWrite(reference!, context)) {
        _pendingWrites.remove(reference.id);
      }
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
      await _resolveOwners(reference, context);
      _checkContext(context);
      final encoded = await _store.read(_key(reference, context));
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
      await _resolveOwners(reference, context);
      _checkContext(context);
      // The handler revokes profile ownership and invalidates each prior
      // generation before this protected entry can be removed.
      await _revocationHandler.invalidate(reference, context);
      _checkContext(context);
      await _store.delete(_key(reference, context));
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

  @override
  Future<void> confirmAttachment(
    CredentialReference reference,
    String profileId,
    OperationContext context,
  ) async {
    _checkContext(context);
    _validateReference(reference);
    final proof = _requirePendingWrite(reference, profileId, context);
    try {
      final owners = await _resolveOwners(reference, context);
      _checkContext(context);
      final attached =
          owners.length == 1 &&
          owners.single.projectId == proof.projectId &&
          owners.single.profileId == proof.profileId;
      if (!attached) throw const CredentialVaultInputException();
      _pendingWrites.remove(reference.id);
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
  Future<void> rollbackUnattached(
    CredentialReference reference,
    String profileId,
    OperationContext context,
  ) async {
    _checkContext(context);
    _validateReference(reference);
    _requirePendingWrite(reference, profileId, context);
    try {
      _requireNoPersistedOwners(
        await _ownerResolver.resolveOwners(reference, context),
      );
      _checkContext(context);
      await _store.delete(_key(reference, context));
      _pendingWrites.remove(reference.id);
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

  _PendingCredentialWrite _requirePendingWrite(
    CredentialReference reference,
    String profileId,
    OperationContext context,
  ) {
    final projectId = context.projectId;
    final proof = _pendingWrites[reference.id];
    if (projectId == null ||
        projectId.isEmpty ||
        profileId.isEmpty ||
        proof == null ||
        proof.projectId != projectId ||
        proof.profileId != profileId) {
      throw const CredentialVaultInputException();
    }
    return proof;
  }

  void _requireNoPersistedOwners(List<CredentialOwner> owners) {
    if (owners.isNotEmpty) throw const CredentialVaultInputException();
  }

  void _checkContext(OperationContext context) => context.checkActive();

  Future<List<CredentialOwner>> _resolveOwners(
    CredentialReference reference,
    OperationContext context,
  ) async {
    _requireProjectScope(context);
    final owners = await _ownerResolver.resolveOwners(reference, context);
    if (owners.isEmpty ||
        owners.any(
          (owner) =>
              owner.projectId != context.projectId ||
              owner.profileId.isEmpty ||
              !isValidProfileIncarnationId(owner.incarnationId) ||
              owner.profileRevision < 0,
        )) {
      throw const CredentialVaultInputException();
    }
    return owners;
  }

  void _requireProjectScope(OperationContext context) {
    if (context.projectId == null || context.projectId!.isEmpty) {
      throw const CredentialVaultInputException();
    }
  }

  void _validateReference(CredentialReference reference) {
    if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(reference.id) ||
        reference.providerId != _providerId) {
      throw const CredentialVaultInputException();
    }
  }

  String _key(CredentialReference reference, OperationContext context) {
    _requireProjectScope(context);
    final projectKey = base64Url.encode(utf8.encode(context.projectId!));
    return '$_keyPrefix.$_providerId.$projectKey.${reference.id}';
  }

  Future<bool> _deleteAfterInterruptedWrite(
    CredentialReference reference,
    OperationContext context,
  ) async {
    try {
      await _store.delete(_key(reference, context));
      return true;
    } catch (_) {
      // Preserve the cancellation/deadline signal and avoid exposing backend
      // errors that could contain sensitive data. The backend must also expire
      // orphaned credentials through its OS-managed lifecycle policy.
      return false;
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

/// Invalidates every project-local owner before a credential is cleared.
///
/// Profile metadata is revoked first, then each prior generation is
/// invalidated, and only then is the protected secret deleted. A missing or
/// mismatched owner, cancellation, persistence error, or invalidation error
/// stops the operation;
/// the vault entry is retained. A credential shared across profiles is removed
/// only after every matching profile has been detached and invalidated.
final class ScopedCredentialRevocationHandler {
  const ScopedCredentialRevocationHandler({
    required CredentialOwnerResolver ownerResolver,
    required SourceInvalidationPort invalidator,
  }) : _ownerResolver = ownerResolver,
       _invalidator = invalidator;

  final CredentialOwnerResolver _ownerResolver;
  final SourceInvalidationPort _invalidator;

  Future<void> invalidate(
    CredentialReference reference,
    OperationContext context,
  ) async {
    _checkProject(context);
    try {
      context.checkActive();
      final owners = await _ownerResolver.resolveOwners(reference, context);
      context.checkActive();
      if (owners.isEmpty) throw const CredentialVaultInputException();

      final seen = <String>{};
      for (final owner in owners) {
        _validateOwner(owner, context);
        if (!seen.add('${owner.projectId}/${owner.profileId}')) {
          throw const CredentialVaultInputException();
        }
        final revoked = await _ownerResolver.revoke(owner, reference, context);
        // Revocation may already be persisted when cancellation arrives. Make
        // the invalidation attempt before honoring that cancellation.
        _validateRevokedOwner(owner, revoked, context);
        await _invalidator.invalidate(
          SourceInvalidationRequest(
            previous: owner.generation,
            current: revoked.generation,
            reason: SourceInvalidationReason.credentialRevoked,
            previousCredential: reference,
          ),
          context,
        );
        context.checkActive();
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

  void _checkProject(OperationContext context) {
    if (context.projectId == null || context.projectId!.isEmpty) {
      throw const CredentialVaultInputException();
    }
  }

  void _validateOwner(CredentialOwner owner, OperationContext context) {
    if (owner.projectId != context.projectId ||
        owner.projectId.isEmpty ||
        owner.profileId.isEmpty ||
        !isValidProfileIncarnationId(owner.incarnationId) ||
        owner.profileRevision < 0) {
      throw const CredentialVaultInputException();
    }
  }

  void _validateRevokedOwner(
    CredentialOwner previous,
    CredentialOwner current,
    OperationContext context,
  ) {
    if (current.projectId != previous.projectId ||
        current.projectId != context.projectId ||
        current.profileId != previous.profileId ||
        current.profileRevision <= previous.profileRevision) {
      throw const CredentialVaultInputException();
    }
  }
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

final class _PendingCredentialWrite {
  const _PendingCredentialWrite({
    required this.projectId,
    required this.profileId,
  });

  final String projectId;
  final String profileId;
}
