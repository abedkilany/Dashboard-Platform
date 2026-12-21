import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_storage_engine/storage_engine.dart';

import 'native_local_import.dart';

/// Host boundary for one authenticated, project-scoped local import source.
///
final class LocalImportRegistration {
  const LocalImportRegistration({
    required this.sourceId,
    required this.authorize,
    required this.protectedKeyStore,
  });

  final String sourceId;
  final AuthorizeLocalDataset authorize;
  final SecureSecretStore protectedKeyStore;

  Future<SecretMaterial> readOrProvisionProjectKey({
    required Directory appPrivateDirectory,
    required OperationContext context,
  }) async {
    context.checkActive();
    if (sourceId.trim().isEmpty ||
        context.projectId?.isNotEmpty != true ||
        context.principalId?.isNotEmpty != true ||
        context.roleId?.isNotEmpty != true ||
        !context.sourceScope.contains(sourceId)) {
      throw const LocalDatasetException('scope_denied');
    }
    return _ProtectedLocalImportKeyProvisioner(
      protectedKeyStore,
      appPrivateDirectory,
    ).readOrProvision(context.projectId!, context);
  }

  /// Binds host authority to a single owner and rechecks it when the database
  /// first opens, so a stale widget cannot initialize storage for a new user.
  NativeLocalImport bind({
    required Directory appPrivateDirectory,
    required OperationContext ownerContext,
    required OperationContext Function() newContext,
  }) {
    final projectId = ownerContext.projectId;
    final principalId = ownerContext.principalId;
    final roleId = ownerContext.roleId;
    if (sourceId.trim().isEmpty ||
        projectId?.isNotEmpty != true ||
        principalId?.isNotEmpty != true ||
        roleId?.isNotEmpty != true ||
        !ownerContext.sourceScope.contains(sourceId)) {
      throw const LocalDatasetException('scope_denied');
    }

    return NativeLocalImport(
      appPrivateDirectory: appPrivateDirectory,
      authorize: authorize,
      sourceId: sourceId,
      ownerContext: ownerContext,
      readEncryptionKey: () async {
        final context = newContext();
        context.checkActive();
        if (context.projectId != projectId ||
            context.principalId != principalId ||
            context.roleId != roleId ||
            !context.sourceScope.contains(sourceId)) {
          throw const LocalDatasetException('scope_denied');
        }
        final key = await readOrProvisionProjectKey(
          appPrivateDirectory: appPrivateDirectory,
          context: context,
        );
        try {
          context.checkActive();
          return key;
        } on Object {
          key.dispose();
          rethrow;
        }
      },
    );
  }
}

/// Reads or provisions a stable random project key in the platform protected
/// store. An OS file lock serializes independent app processes; the lock file
/// contains no key material. Missing protected keys never replace an existing
/// encrypted database.
final class _ProtectedLocalImportKeyProvisioner {
  _ProtectedLocalImportKeyProvisioner(this._store, this._appDirectory);

  static final Map<String, Future<void>> _tails = <String, Future<void>>{};
  static final Random _random = Random.secure();
  final SecureSecretStore _store;
  final Directory _appDirectory;

  Future<SecretMaterial> readOrProvision(
    String projectId,
    OperationContext context,
  ) async {
    final projectBytes = utf8.encode(projectId);
    if (projectBytes.isEmpty || projectBytes.length > 128) {
      throw const LocalDatasetException('scope_denied');
    }
    final slot =
        'dashboard.local-import.key.v1.${base64Url.encode(projectBytes)}';
    return _withSlotLock(slot, () async {
      context.checkActive();
      final projectDirectory = Directory.fromUri(
        _appDirectory.absolute.uri.resolve(
          'projects/${base64Url.encode(projectBytes)}/',
        ),
      );
      final directory = Directory.fromUri(
        projectDirectory.uri.resolve('local-source-data/'),
      );
      await directory.create(recursive: true);
      final database = File.fromUri(
        directory.uri.resolve('imports-encrypted-v1.sqlite'),
      );
      final lockFile = File.fromUri(
        directory.uri.resolve('local-import-key-provision-v1.lock'),
      );
      RandomAccessFile? lock;
      try {
        lock = await lockFile.open(mode: FileMode.append);
        await lock.lock(FileLock.exclusive);
        context.checkActive();
        final existing = await _store.read(slot);
        context.checkActive();
        if (existing != null) return _decodeKey(existing);
        if (await database.exists()) {
          throw const LocalDatasetException('key_unavailable');
        }

        final candidate = List<int>.generate(32, (_) => _random.nextInt(256));
        final encoded = base64Encode(candidate);
        try {
          await _store.write(slot, encoded);
          context.checkActive();
          final verified = await _store.read(slot);
          context.checkActive();
          if (verified != encoded) {
            throw const LocalDatasetException('key_provisioning_failed');
          }
          return SecretMaterial(candidate);
        } finally {
          candidate.fillRange(0, candidate.length, 0);
        }
      } on OperationCancelled {
        rethrow;
      } on OperationDeadlineExceeded {
        rethrow;
      } on LocalDatasetException {
        rethrow;
      } on Object {
        throw const LocalDatasetException('key_unavailable');
      } finally {
        if (lock != null) {
          try {
            await lock.unlock();
          } on Object {
            // Closing the descriptor releases the OS lock on every platform.
          }
          await lock.close();
        }
      }
    });
  }

  SecretMaterial _decodeKey(String encoded) {
    try {
      final bytes = base64Decode(encoded);
      try {
        if (bytes.length != 32 || base64Encode(bytes) != encoded) {
          throw const LocalDatasetException('key_invalid');
        }
        return SecretMaterial(bytes);
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    } on FormatException {
      throw const LocalDatasetException('key_invalid');
    }
  }

  Future<T> _withSlotLock<T>(String slot, Future<T> Function() action) async {
    final previous = _tails[slot] ?? Future<void>.value();
    final release = Completer<void>();
    final current = previous.then((_) => release.future);
    _tails[slot] = current;
    await previous;
    try {
      return await action();
    } finally {
      release.complete();
      if (identical(_tails[slot], current)) _tails.remove(slot);
    }
  }
}
