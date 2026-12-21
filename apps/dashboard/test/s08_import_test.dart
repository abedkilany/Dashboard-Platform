// Source-only S08 host registration checks. Do not run during Part A.
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_app/bootstrap/local_import_registration.dart';
import 'package:dashboard_app/bootstrap/native_local_import.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:test/test.dart';

void main() {
  group('S08 local import host registration', () {
    test('binds only for an authenticated owner with source scope', () {
      final owner = _context();
      final registration = LocalImportRegistration(
        sourceId: 'local-source',
        authorize: (_, _, _, _) async => true,
        protectedKeyStore: _MemoryProtectedStore(),
      );

      final service = registration.bind(
        appPrivateDirectory: Directory.systemTemp,
        ownerContext: owner,
        newContext: () => _context(),
      );

      expect(service, isA<NativeLocalImport>());
    });

    test('rejects owner contexts without the registered source', () {
      final registration = LocalImportRegistration(
        sourceId: 'local-source',
        authorize: (_, _, _, _) async => true,
        protectedKeyStore: _MemoryProtectedStore(),
      );

      expect(
        () => registration.bind(
          appPrivateDirectory: Directory.systemTemp,
          ownerContext: _context(sourceScope: const ['other-source']),
          newContext: () => _context(),
        ),
        throwsA(
          isA<LocalDatasetException>().having(
            (error) => error.code,
            'code',
            'scope_denied',
          ),
        ),
      );
    });

    test('refuses empty registration source identifiers', () {
      final registration = LocalImportRegistration(
        sourceId: ' ',
        authorize: (_, _, _, _) async => true,
        protectedKeyStore: _MemoryProtectedStore(),
      );

      expect(
        () => registration.bind(
          appPrivateDirectory: Directory.systemTemp,
          ownerContext: _context(),
          newContext: () => _context(),
        ),
        throwsA(isA<LocalDatasetException>()),
      );
    });

    test('database key loading is deferred until encrypted storage opens', () {
      final store = _MemoryProtectedStore();
      final registration = LocalImportRegistration(
        sourceId: 'local-source',
        authorize: (_, _, _, _) async => true,
        protectedKeyStore: store,
      );

      registration.bind(
        appPrivateDirectory: Directory.systemTemp,
        ownerContext: _context(),
        newContext: () => _context(),
      );

      expect(store.entries, isEmpty);
    });

    test('provisions and reuses one 256-bit project key', () async {
      final root = await Directory.systemTemp.createTemp('s08-local-import-');
      addTearDown(() => root.delete(recursive: true));
      final store = _MemoryProtectedStore();
      final registration = LocalImportRegistration(
        sourceId: 'local-source',
        authorize: (_, _, _, _) async => true,
        protectedKeyStore: store,
      );

      final first = await registration.readOrProvisionProjectKey(
        appPrivateDirectory: root,
        context: _context(),
      );
      final firstBytes = first.exposeForVault();
      first.dispose();
      final second = await registration.readOrProvisionProjectKey(
        appPrivateDirectory: root,
        context: _context(),
      );
      final secondBytes = second.exposeForVault();
      second.dispose();

      expect(firstBytes, hasLength(32));
      expect(secondBytes, firstBytes);
      firstBytes.fillRange(0, firstBytes.length, 0);
      secondBytes.fillRange(0, secondBytes.length, 0);
      expect(store.entries, hasLength(1));
    });

    test('does not replace a missing protected key for an existing database', () async {
      final root = await Directory.systemTemp.createTemp('s08-local-import-');
      addTearDown(() => root.delete(recursive: true));
      final dataDirectory = Directory.fromUri(
        root.absolute.uri.resolve(
          'projects/${base64Url.encode(utf8.encode('project-1'))}/local-source-data/',
        ),
      );
      await dataDirectory.create(recursive: true);
      await File.fromUri(
        dataDirectory.uri.resolve('imports-encrypted-v1.sqlite'),
      ).create();
      final store = _MemoryProtectedStore();
      final registration = LocalImportRegistration(
        sourceId: 'local-source',
        authorize: (_, _, _, _) async => true,
        protectedKeyStore: store,
      );

      await expectLater(
        registration.readOrProvisionProjectKey(
          appPrivateDirectory: root,
          context: _context(),
        ),
        throwsA(isA<LocalDatasetException>()),
      );
      expect(store.entries, isEmpty);
    });
  });
}

OperationContext _context({
  List<String> sourceScope = const ['local-source'],
}) => OperationContext(
  correlationId: 's08-import-test',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'principal-1',
  roleId: 'role-1',
  sourceScope: sourceScope,
);

final class _MemoryProtectedStore implements SecureSecretStore {
  final Map<String, String> entries = {};

  @override
  Future<String?> read(String key) async => entries[key];

  @override
  Future<void> write(String key, String encodedSecret) async {
    entries[key] = encodedSecret;
  }

  @override
  Future<void> delete(String key) async {
    entries.remove(key);
  }
}
