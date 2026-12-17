import 'package:dashboard_connection_engine/connection_engine.dart';
import 'package:test/test.dart';

void main() {
  const reference = CredentialReference(
    id: '01234567890123456789012345678901',
    providerId: 'sql-server',
  );

  test('resolves and revokes only owners in the active project', () async {
    final profiles = _Profiles()
      ..items['p1'] = _profile(
        'p1',
        projectId: 'project-1',
        reference: reference,
      )
      ..items['p2'] = _profile(
        'p2',
        projectId: 'project-2',
        reference: reference,
      );
    final resolver = ConnectionProfileCredentialOwnerResolver(profiles);
    final context = _context('project-1');

    final owners = await resolver.resolveOwners(reference, context);
    expect(owners.map((owner) => owner.profileId), ['p1']);
    final next = await resolver.revoke(owners.single, reference, context);

    expect(next.projectId, 'project-1');
    expect(next.profileId, 'p1');
    expect(next.profileRevision, 2);
    expect(profiles.items['p1']?.credential, isNull);
    expect(profiles.items['p1']?.revision, 2);
    expect(profiles.items['p2']?.credential, reference);
    expect(profiles.items['p2']?.revision, 1);
  });

  test('rejects empty project scope and stale owner revision', () async {
    final profiles = _Profiles()
      ..items['p1'] = _profile(
        'p1',
        projectId: 'project-1',
        reference: reference,
      );
    final resolver = ConnectionProfileCredentialOwnerResolver(profiles);
    await expectLater(
      resolver.resolveOwners(reference, _context(null)),
      throwsA(isA<ProfileProjectScopeException>()),
    );

    final owner = (await resolver.resolveOwners(
      reference,
      _context('project-1'),
    )).single;
    profiles.items['p1'] = _profile(
      'p1',
      projectId: 'project-1',
      reference: reference,
      revision: 2,
    );
    await expectLater(
      resolver.revoke(owner, reference, _context('project-1')),
      throwsA(isA<ProfileCredentialOwnerChangedException>()),
    );
    expect(profiles.items['p1']?.credential, reference);
    expect(profiles.items['p1']?.revision, 2);
  });

  test(
    'rejects owner from a deleted profile incarnation after recreation',
    () async {
      final profiles = _Profiles()
        ..items['p1'] = _profile(
          'p1',
          projectId: 'project-1',
          reference: reference,
        );
      final resolver = ConnectionProfileCredentialOwnerResolver(profiles);
      final stale = (await resolver.resolveOwners(
        reference,
        _context('project-1'),
      )).single;
      profiles.items['p1'] = _profile(
        'p1',
        projectId: 'project-1',
        reference: reference,
        incarnationId: '00000000000000000000000000000002',
      );

      await expectLater(
        resolver.revoke(stale, reference, _context('project-1')),
        throwsA(isA<ProfileCredentialOwnerChangedException>()),
      );
    },
  );
}

OperationContext _context(String? projectId) => OperationContext(
  correlationId: 'resolver-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2099),
  projectId: projectId,
);

ConnectionProfile _profile(
  String id, {
  required String projectId,
  required CredentialReference reference,
  int revision = 1,
  String? incarnationId,
}) => ConnectionProfile(
  id: id,
  incarnationId: incarnationId ?? '00000000000000000000000000000001',
  projectId: projectId,
  name: 'Profile $id',
  providerId: 'sql-server',
  endpoint: Uri(scheme: 'tcp', host: 'db.example', port: 1433),
  credential: reference,
  parameters: const {},
  revision: revision,
);

final class _Profiles implements ConnectionProfilePort {
  final Map<String, ConnectionProfile> items = {};

  @override
  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context,
  ) async => throw UnimplementedError();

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
      throw StateError('stale profile revision');
    }
    items[profile.id] = profile;
    return profile;
  }
}
