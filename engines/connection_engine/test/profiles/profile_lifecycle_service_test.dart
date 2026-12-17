import 'package:dashboard_connection_engine/connection_engine.dart';
import 'package:test/test.dart';

void main() {
  test('create rejects a duplicate scoped profile name', () async {
    final store = _Profiles()..items['other'] = _profile('other', 'Primary');
    final service = ProfileLifecycleService(
      profiles: store,
      invalidator: _Invalidator(),
    );
    expect(
      () => service.create(_draft('new', 'primary'), _context()),
      throwsA(isA<ProfileValidationException>()),
    );
  });

  test('replace invalidates prior source state after persistence', () async {
    final store = _Profiles()..items['p1'] = _profile('p1', 'Warehouse');
    final invalidator = _Invalidator();
    final service = ProfileLifecycleService(
      profiles: store,
      invalidator: invalidator,
    );
    final updated = await service.replace(
      _draft('p1', 'Warehouse', host: 'new.example'),
      1,
      _context(),
    );
    expect(updated.revision, 2);
    expect(invalidator.calls, 1);
  });
}

OperationContext _context() => OperationContext(
  correlationId: 'test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2099),
);

ConnectionProfileDraft _draft(
  String id,
  String name, {
  String host = 'db.example',
}) => ConnectionProfileDraft(
  id: id,
  name: name,
  providerId: 'postgresql',
  endpoint: Uri(scheme: 'tcp', host: host, port: 5432),
);

ConnectionProfile _profile(String id, String name) => ConnectionProfile(
  id: id,
  name: name,
  providerId: 'postgresql',
  endpoint: Uri(scheme: 'tcp', host: 'db.example', port: 5432),
  credential: null,
  parameters: const {},
  revision: 1,
);

final class _Profiles implements ConnectionProfilePort {
  final Map<String, ConnectionProfile> items = {};

  @override
  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context,
  ) async {
    final profile = ConnectionProfile(
      id: draft.id,
      name: draft.name,
      providerId: draft.providerId,
      endpoint: draft.endpoint,
      credential: null,
      parameters: draft.parameters,
      revision: 1,
    );
    items[profile.id] = profile;
    return profile;
  }

  @override
  Future<void> delete(
    String id,
    int expectedRevision,
    OperationContext context,
  ) async => items.remove(id);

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
    final current = items[profile.id]!;
    if (current.revision != expectedRevision)
      throw StateError('stale revision');
    items[profile.id] = profile;
    return profile;
  }
}

final class _Invalidator implements ProfileInvalidationPort {
  int calls = 0;

  @override
  Future<void> invalidate(
    ProfileReplacement change,
    OperationContext context,
  ) async {
    calls++;
  }
}
