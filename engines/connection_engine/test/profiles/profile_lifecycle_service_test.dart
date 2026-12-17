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

  test('same profile name is permitted in a different project scope', () async {
    final store = _Profiles()
      ..items['other-project'] = _profile(
        'other-project',
        'Warehouse',
        projectId: 'project-2',
      );
    final service = ProfileLifecycleService(
      profiles: store,
      invalidator: _Invalidator(),
    );
    final created = await service.create(
      _draft('new', 'Warehouse'),
      _context(),
    );
    expect(created.projectId, 'project-1');
  });

  test('create rejects a context scoped to a different project', () async {
    final service = ProfileLifecycleService(
      profiles: _Profiles(),
      invalidator: _Invalidator(),
    );
    expect(
      () => service.create(
        _draft('p1', 'Warehouse'),
        _context(projectId: 'project-2'),
      ),
      throwsA(isA<ProfileProjectScopeException>()),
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
      store.items['p1']!.incarnationId,
      1,
      _context(),
    );
    expect(updated.revision, 2);
    expect(invalidator.calls, 1);
    expect(
      invalidator.request?.reason,
      SourceInvalidationReason.profileReplaced,
    );
    expect(invalidator.request?.previous.profileRevision, 1);
    expect(invalidator.request?.current.profileRevision, 2);
    expect(store.items['p1']?.revision, 2);
  });

  test(
    'replacement invalidation failure reports the persisted generation',
    () async {
      final store = _Profiles()..items['p1'] = _profile('p1', 'Warehouse');
      final invalidator = _Invalidator()..failure = StateError('closed');
      final service = ProfileLifecycleService(
        profiles: store,
        invalidator: invalidator,
      );
      await expectLater(
        service.replace(
          _draft('p1', 'Warehouse', host: 'new.example'),
          store.items['p1']!.incarnationId,
          1,
          _context(),
        ),
        throwsA(
          isA<ProfileInvalidationException>().having(
            (error) => error.persistedProfile.revision,
            'persisted revision',
            2,
          ),
        ),
      );
      expect(store.items['p1']?.revision, 2);
    },
  );
  test('stale draft cannot replace a recreated same-ID profile', () async {
    final original = _profile('p1', 'Original');
    final recreated = _profile(
      'p1',
      'Recreated',
      incarnationId: '00000000000000000000000000000002',
    );
    final store = _Profiles()..items['p1'] = recreated;
    final invalidator = _Invalidator();
    final service = ProfileLifecycleService(
      profiles: store,
      invalidator: invalidator,
    );
    await expectLater(
      service.replace(
        _draft('p1', 'Stale'),
        original.incarnationId,
        original.revision,
        _context(),
      ),
      throwsA(isA<ProfileGenerationConflictException>()),
    );
    expect(store.items['p1'], same(recreated));
    expect(invalidator.calls, 0);
    final updated = await service.replace(
      _draft('p1', 'Current'),
      recreated.incarnationId,
      recreated.revision,
      _context(),
    );
    expect(updated.name, 'Current');
    expect(updated.incarnationId, recreated.incarnationId);
    expect(invalidator.calls, 1);
  });
}

OperationContext _context({String projectId = 'project-1'}) => OperationContext(
  correlationId: 'test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2099),
  projectId: projectId,
);

ConnectionProfileDraft _draft(
  String id,
  String name, {
  String host = 'db.example',
}) => ConnectionProfileDraft(
  id: id,
  projectId: 'project-1',
  name: name,
  providerId: 'postgresql',
  endpoint: Uri(scheme: 'tcp', host: host, port: 5432),
);

ConnectionProfile _profile(
  String id,
  String name, {
  String projectId = 'project-1',
  String incarnationId = '00000000000000000000000000000001',
}) => ConnectionProfile(
  id: id,
  incarnationId: incarnationId,
  projectId: projectId,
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
      incarnationId: '00000000000000000000000000000001',
      projectId: draft.projectId,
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
    final current = items[profile.id]!;
    if (current.revision != expectedRevision ||
        current.incarnationId != profile.incarnationId ||
        current.projectId != context.projectId) {
      throw StateError('stale profile generation');
    }
    items[profile.id] = profile;
    return profile;
  }
}

final class _Invalidator implements SourceInvalidationPort {
  int calls = 0;
  SourceInvalidationRequest? request;
  Object? failure;

  @override
  Future<void> invalidate(
    SourceInvalidationRequest request,
    OperationContext context,
  ) async {
    calls++;
    this.request = request;
    if (failure != null) throw failure!;
  }
}
