import 'package:dashboard_connection_engine/src/adapters/profile_source_resolver.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('resolves separate project profiles with opaque credentials', () async {
    final store = _ProfileStore()
      ..items['sql'] = _profile('sql', 'sql_server')
      ..items['api'] = _profile('api', 'web_api');
    final resolved = await _resolver(store).resolve(['sql', 'api'], _context());
    expect(resolved.map((source) => source.profileId), ['sql', 'api']);
    expect(resolved.map((source) => source.providerId), ['sql_server', 'web_api']);
    expect(resolved.first.credential?.id, 'credential-sql');
    expect(resolved.first.toString(), isNot(contains('credential-sql')));
  });

  test('rejects duplicate IDs and profiles from a different project', () async {
    final store = _ProfileStore()
      ..items['sql'] = _profile('sql', 'sql_server')
      ..items['foreign'] = _profile('foreign', 'sql_server', projectId: 'other');
    expect(() => _resolver(store).resolve(['sql', 'sql'], _context()),
        throwsA(isA<SourceProfileResolutionException>()));
    expect(() => _resolver(store).resolve(['foreign'], _context()),
        throwsA(isA<SourceProfileResolutionException>()));
  });

  test('rejects malformed identity, unsupported provider and missing credential', () async {
    final store = _ProfileStore()
      ..items['bad'] = _profile('bad', 'sql_server', incarnation: 'bad')
      ..items['stale'] = _profile('stale', 'sql_server', revision: 0)
      ..items['mismatch'] = _profile('mismatch', 'sql_server',
          credential: const CredentialReference(id: 'opaque', providerId: 'web_api'))
      ..items['unsupported'] = _profile('unsupported', 'other')
      ..items['anonymous'] = _profile('anonymous', 'sql_server', omitCredential: true);
    for (final id in ['bad', 'stale', 'mismatch', 'unsupported', 'anonymous']) {
      await expectLater(() => _resolver(store).resolve([id], _context()),
          throwsA(isA<SourceProfileResolutionException>()));
    }
  });
}

ProfileSourceResolver _resolver(_ProfileStore store) => ProfileSourceResolver(
  profiles: store,
  supportedProviders: const {'sql_server', 'web_api'},
  credentialRequiredProviders: const {'sql_server', 'web_api'},
);

OperationContext _context({String? projectId = 'project'}) => OperationContext(
  correlationId: 'request',
  projectId: projectId,
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
);

ConnectionProfile _profile(
  String id,
  String provider, {
  String projectId = 'project',
  String incarnation = '0123456789abcdef0123456789abcdef',
  CredentialReference? credential,
  bool omitCredential = false,
  int revision = 1,
}) => ConnectionProfile(
  id: id,
  incarnationId: incarnation,
  projectId: projectId,
  name: id,
  providerId: provider,
  endpoint: Uri.parse('https://example.test'),
  credential: omitCredential ? null :
      (credential ?? CredentialReference(id: 'credential-$id', providerId: provider)),
  parameters: const {},
  revision: revision,
);

final class _ProfileStore implements ConnectionProfilePort {
  final Map<String, ConnectionProfile> items = {};

  @override
  Future<ConnectionProfile?> getById(String id, OperationContext context) async => items[id];

  @override
  Future<List<ConnectionProfile>> list(OperationContext context) async => items.values.toList();

  @override
  Future<ConnectionProfile> create(ConnectionProfileDraft draft, OperationContext context) =>
      throw UnimplementedError();

  @override
  Future<void> delete(String id, String expectedIncarnationId, int expectedRevision,
      OperationContext context) => throw UnimplementedError();

  @override
  Future<ConnectionProfile> replace(ConnectionProfile profile, int expectedRevision,
      OperationContext context) => throw UnimplementedError();
}
