import 'package:dashboard_connection_engine/connection_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'save persists only vault reference and disposes secret material',
    () async {
      final callerBytes = 'fixture-secret'.codeUnits;
      final secret = SecretMaterial(callerBytes);
      final profiles = _Profiles();
      final vault = _Vault();
      final service = _service(profiles, vault);

      final result = await service.createWithCredential(
        _draft('p1'),
        secret,
        _context(),
      );

      expect(result, isA<EngineSuccess<ConnectionProfile>>());
      final profile = (result as EngineSuccess<ConnectionProfile>).value;
      expect(profile.credential?.id, 'vault-ref-p1');
      expect(secret.isDisposed, isTrue);
      expect(secret.toString(), 'SecretMaterial([REDACTED])');
      expect(String.fromCharCodes(callerBytes), 'fixture-secret');
      expect(vault.deleted, isEmpty);
    },
  );

  test('profile-save failure rolls back the new vault entry', () async {
    final profiles = _Profiles()..failCreate = true;
    final vault = _Vault();
    final secret = SecretMaterial('fixture-secret'.codeUnits);
    final result = await _service(
      profiles,
      vault,
    ).createWithCredential(_draft('p1'), secret, _context());

    expect(result, isA<EngineFailed<ConnectionProfile>>());
    expect(vault.deleted, ['vault-ref-p1']);
    expect(secret.isDisposed, isTrue);
  });

  test('reconnect resolves credential reference and disposes secret', () async {
    final profiles = _Profiles()..items['p1'] = _profile('p1');
    final vault = _Vault()
      ..entries['vault-ref-p1'] = SecretMaterial('fixture-secret'.codeUnits);
    final connector = _Connector();
    final service = ProfileCredentialService(
      profileLifecycle: ProfileLifecycleService(
        profiles: profiles,
        invalidator: _Invalidator(),
      ),
      vault: vault,
      connector: connector,
    );

    final result = await service.reconnect('p1', _context());

    expect(result, isA<EngineSuccess<SessionRef>>());
    expect(connector.connectedCredentialId, 'vault-ref-p1');
    expect(vault.lastRead?.isDisposed, isTrue);
  });
  test('rejects a session opened while its profile is replaced', () async {
    final profiles = _Profiles()..items['p1'] = _profile('p1');
    final vault = _Vault()..entries['vault-ref-p1'] = SecretMaterial([1, 2, 3]);
    final connector = _Connector()
      ..onConnect = () => profiles.items.remove('p1');
    final service = ProfileCredentialService(
      profileLifecycle: ProfileLifecycleService(
        profiles: profiles,
        invalidator: _Invalidator(),
      ),
      vault: vault,
      connector: connector,
    );
    final result = await service.reconnect('p1', _context());
    expect(result, isA<EngineFailed<SessionRef>>());
    expect(connector.closed, isTrue);
    expect(vault.lastRead?.isDisposed, isTrue);
  });

  test('rejects same-ID recreation while a connection is opening', () async {
    final profiles = _Profiles()..items['p1'] = _profile('p1');
    final vault = _Vault()..entries['vault-ref-p1'] = SecretMaterial([1, 2, 3]);
    final connector = _Connector()
      ..onConnect = () => profiles.items['p1'] = ConnectionProfile(
        id: 'p1',
        incarnationId: '00000000000000000000000000000002',
        projectId: 'project-1',
        name: 'Warehouse',
        providerId: 'postgresql',
        endpoint: Uri(scheme: 'tcp', host: 'db.example', port: 5432),
        credential: CredentialReference(
          id: 'vault-ref-p1',
          providerId: 'postgresql',
        ),
        parameters: const {},
        revision: 1,
      );
    final service = ProfileCredentialService(
      profileLifecycle: ProfileLifecycleService(
        profiles: profiles,
        invalidator: _Invalidator(),
      ),
      vault: vault,
      connector: connector,
    );

    final result = await service.reconnect('p1', _context());

    expect(result, isA<EngineFailed<SessionRef>>());
    expect(connector.closed, isTrue);
  });
}

OperationContext _context() => OperationContext(
  correlationId: 'credential-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2099),
  projectId: 'project-1',
);

ConnectionProfileDraft _draft(String id) => ConnectionProfileDraft(
  id: id,
  projectId: 'project-1',
  name: 'Warehouse',
  providerId: 'postgresql',
  endpoint: Uri(scheme: 'tcp', host: 'db.example', port: 5432),
);

ConnectionProfile _profile(String id) => ConnectionProfile(
  id: id,
  incarnationId: '00000000000000000000000000000001',
  projectId: 'project-1',
  name: 'Warehouse',
  providerId: 'postgresql',
  endpoint: Uri(scheme: 'tcp', host: 'db.example', port: 5432),
  credential: CredentialReference(
    id: 'vault-ref-$id',
    providerId: 'postgresql',
  ),
  parameters: const {},
  revision: 1,
);

ProfileCredentialService _service(_Profiles profiles, _Vault vault) =>
    ProfileCredentialService(
      profileLifecycle: ProfileLifecycleService(
        profiles: profiles,
        invalidator: _Invalidator(),
      ),
      vault: vault,
      connector: _Connector(),
    );

final class _Profiles implements ConnectionProfilePort {
  final Map<String, ConnectionProfile> items = {};
  bool failCreate = false;

  @override
  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context,
  ) async {
    if (failCreate) throw StateError('fixture failure');
    final profile = ConnectionProfile(
      id: draft.id,
      incarnationId: '00000000000000000000000000000001',
      projectId: draft.projectId,
      name: draft.name,
      providerId: draft.providerId,
      endpoint: draft.endpoint,
      credential: draft.credential,
      parameters: draft.parameters,
      revision: 1,
    );
    items[profile.id] = profile;
    return profile;
  }

  @override
  Future<void> delete(
    String id,
    String expectedIncarnationId,
    int expectedRevision,
    OperationContext context,
  ) async {
    final current = items[id];
    if (current == null ||
        current.incarnationId != expectedIncarnationId ||
        current.revision != expectedRevision ||
        current.projectId != context.projectId) {
      throw StateError('stale profile generation');
    }
    items.remove(id);
  }

  @override
  Future<ConnectionProfile?> getById(
    String id,
    OperationContext context,
  ) async => items[id];

  @override
  Future<List<ConnectionProfile>> list(OperationContext context) async =>
      items.values.toList();

  @override
  Future<ConnectionProfile> replace(
    ConnectionProfile profile,
    int expectedRevision,
    OperationContext context,
  ) async {
    final current = items[profile.id];
    if (current == null ||
        current.revision != expectedRevision ||
        current.incarnationId != profile.incarnationId ||
        current.projectId != context.projectId) {
      throw StateError('stale profile generation');
    }
    items[profile.id] = profile;
    return profile;
  }
}

final class _Vault implements CredentialVaultPort {
  final Map<String, SecretMaterial> entries = {};
  final List<String> deleted = [];
  SecretMaterial? lastRead;

  @override
  Future<void> confirmAttachment(
    CredentialReference reference,
    String profileId,
    OperationContext context,
  ) async {}

  @override
  Future<void> delete(
    CredentialReference reference,
    OperationContext context,
  ) async {
    deleted.add(reference.id);
    entries.remove(reference.id)?.dispose();
  }

  @override
  Future<void> rollbackUnattached(
    CredentialReference reference,
    String profileId,
    OperationContext context,
  ) async => delete(reference, context);

  @override
  Future<SecretMaterial?> read(
    CredentialReference reference,
    OperationContext context,
  ) async {
    final stored = entries[reference.id];
    if (stored == null) return null;
    lastRead = SecretMaterial(stored.exposeForVault());
    return lastRead;
  }

  @override
  Future<CredentialReference> put(
    String profileId,
    SecretMaterial secret,
    OperationContext context,
  ) async {
    final reference = CredentialReference(
      id: 'vault-ref-$profileId',
      providerId: 'postgresql',
    );
    entries[reference.id] = SecretMaterial(secret.exposeForVault());
    return reference;
  }
}

final class _Connector implements ConnectorPort {
  String? connectedCredentialId;
  void Function()? onConnect;
  bool closed = false;

  @override
  Future<EngineResult<void>> cancel(
    SessionRef session,
    RequestId requestId,
    OperationContext context,
  ) async => const EngineResult<void>.success(null);

  @override
  Future<EngineResult<void>> close(
    SessionRef session,
    OperationContext context,
  ) async {
    closed = true;
    return const EngineResult<void>.success(null);
  }

  @override
  Future<EngineResult<SessionRef>> connect(
    ConnectionProfile profile,
    SecretMaterial? secret,
    OperationContext context,
  ) async {
    connectedCredentialId = profile.credential?.id;
    if (secret != null) secret.exposeForVault();
    onConnect?.call();
    return const EngineResult<SessionRef>.success(
      SessionRef('fixture-session'),
    );
  }

  @override
  Stream<EngineResult<QueryBatch>> execute(
    SessionRef session,
    AuthorizedPlan plan,
    OperationContext context,
  ) => const Stream.empty();

  @override
  Future<EngineResult<ObservedGrants>> grants(
    SessionRef session,
    SecurityResource scope,
    OperationContext context,
  ) async => EngineResult<ObservedGrants>.failure(
    const EngineFailure(code: 'not_used', message: 'Not used.'),
  );

  @override
  Future<EngineResult<Page<CatalogDatabase>>> listDatabases(
    SessionRef session,
    PageRequest page,
    OperationContext context,
  ) async => const EngineResult<Page<CatalogDatabase>>.failure(
    EngineFailure(code: 'not_used', message: 'Not used.'),
  );

  @override
  Future<EngineResult<SchemaSnapshot>> schema(
    SessionRef session,
    DatabaseId database,
    PageRequest page,
    OperationContext context,
  ) async => const EngineResult<SchemaSnapshot>.failure(
    EngineFailure(code: 'not_used', message: 'Not used.'),
  );
}

final class _Invalidator implements SourceInvalidationPort {
  @override
  Future<void> invalidate(
    SourceInvalidationRequest request,
    OperationContext context,
  ) async {}
}
