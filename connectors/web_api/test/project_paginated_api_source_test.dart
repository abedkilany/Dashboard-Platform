import 'dart:convert';
import 'dart:io';

import 'package:dashboard_connector_web_api/src/public_api_network.dart';
import 'package:dashboard_connector_web_api/web_api.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

const _generation = SourceGenerationStamp(
  projectId: 'project',
  profileId: 'profile',
  incarnationId: '0123456789abcdef0123456789abcdef',
  profileRevision: 2,
  sourceId: 'source',
);

OperationContext _context({String role = 'analyst'}) => OperationContext(
  correlationId: 'fixture',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project',
  principalId: 'user',
  roleId: role,
  sourceScope: const ['source'],
);

void main() {
  test(
    'reads only approved paths, under current policy, across pages',
    () async {
      final fixture = _Fixture();
      await fixture.save(readers: [(principal: 'user', role: 'analyst')]);
      final source = ProjectPaginatedApiSource.withTransport(
        authority: fixture.authority,
        transport: fixture.transport,
      );
      final pages = await source
          .readPages(
            profileId: 'profile',
            alias: 'sales',
            routeId: 'orders',
            context: _context(),
            pageSize: 1,
          )
          .toList();
      expect(pages, [
        [
          {'amount': 3},
        ],
        [
          {'amount': 5},
        ],
      ]);
      expect(fixture.transport.targets.map((uri) => uri.path), [
        '/v1/orders',
        '/v1/orders',
      ]);
      expect(fixture.transport.targets.last.queryParameters, {
        'limit': '1',
        'cursor': 'next',
      });
      expect(fixture.transport.targets.any((uri) => uri.hasFragment), isFalse);

      await expectLater(
        source
            .readPages(
              profileId: 'profile',
              alias: 'sales',
              routeId: 'admin',
              context: _context(),
              pageSize: 1,
            )
            .toList(),
        throwsA(isA<ApiPolicyException>()),
      );
      expect(fixture.transport.targets, hasLength(2));
    },
  );

  test(
    'stops pagination when the persisted policy revokes the reader',
    () async {
      final fixture = _Fixture();
      await fixture.save(readers: [(principal: 'user', role: 'analyst')]);
      final source = ProjectPaginatedApiSource.withTransport(
        authority: fixture.authority,
        transport: fixture.transport,
      );
      var visiblePages = 0;
      await expectLater(
        source
            .readPages(
              profileId: 'profile',
              alias: 'sales',
              routeId: 'orders',
              context: _context(),
              pageSize: 1,
            )
            .asyncMap((_) async {
              visiblePages++;
              await fixture.save(revision: 2, readers: const []);
            })
            .toList(),
        throwsA(isA<ApiExecutionException>()),
      );
      expect(visiblePages, 1);
      expect(fixture.transport.targets, hasLength(1));
    },
  );

  test(
    'public socket policy rejects local, service and translated addresses',
    () {
      for (final input in [
        '127.0.0.1',
        '10.1.2.3',
        '169.254.169.254',
        '100.64.1.2',
        '172.31.0.1',
        '192.168.0.1',
        '::1',
        'fc00::1',
        '::ffff:127.0.0.1',
        '2002::1',
        '2001:db8::1',
      ]) {
        expect(
          isPublicApiAddress(InternetAddress(input)),
          isFalse,
          reason: input,
        );
      }
      expect(isPublicApiAddress(InternetAddress('8.8.8.8')), isTrue);
      expect(isPublicApiAddress(InternetAddress('2606:4700::1111')), isTrue);
    },
  );
}

final class _Fixture {
  final storage = _Storage();
  final profiles = _Profiles();
  late final policies = ProjectApiRouteRepository(
    storage: storage,
    profiles: profiles,
    authorizeWrite: (_, _) async => true,
  );
  late final authority = ProjectApiExecutionAuthority(
    policies: policies,
    authorizeCredential: (_, _, _) async => true,
    resolvePrivacy: (stamp, _) async => SourcePrivacyStamp(
      generation: stamp,
      label: SourcePrivacyLabel.internal,
      policyRevision: 1,
      labelRevision: 1,
      purposeId: 'import',
      audienceId: 'analyst',
      evidenceId: 'privacy',
    ),
  );
  late final transport = _FixtureTransport(authority);

  Future<void> save({
    int revision = 1,
    required List<ApiPolicySubject> readers,
  }) => policies.save(
    policy: ProjectApiRoutePolicy(
      generation: _generation,
      revision: revision,
      alias: 'sales',
      routes: const {'orders': 'orders'},
      readers: readers,
    ),
    expectedProjectRevision: storage.project.revision,
    expectedPolicyRevision: revision == 1 ? null : revision - 1,
    context: _context(),
  );
}

final class _FixtureTransport implements AuthenticatedApiTransportPort {
  _FixtureTransport(this.authority);
  final ProjectApiExecutionAuthority authority;
  final targets = <Uri>[];

  @override
  Future<ApiTransportResponse> sendGet({
    required Uri uri,
    required CredentialReference credential,
    required SourceGenerationStamp generation,
    required int maxResponseBytes,
    required OperationContext context,
  }) async {
    if (!await authority.permitsTransport(
      credential,
      generation,
      uri,
      context,
    )) {
      throw const ApiExecutionException('fixture_transport_denied');
    }
    targets.add(uri);
    final secondPage = uri.queryParameters.containsKey('cursor');
    return ApiTransportResponse(
      statusCode: 200,
      body: Stream.value(
        utf8.encode(
          jsonEncode({
            'rows': [
              {'amount': secondPage ? 5 : 3},
            ],
            'nextCursor': secondPage ? null : 'next',
          }),
        ),
      ),
    );
  }
}

final class _Storage implements StoragePort {
  ProjectDocument project = ProjectDocument(
    id: 'project',
    name: 'fixture',
    schemaVersion: 1,
    revision: 1,
    updatedAt: DateTime.utc(2026),
    data: const {},
  );

  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async => id == project.id ? project : null;

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) async {
    if (write.expectedRevision != project.revision) throw StateError('stale');
    return project = ProjectDocument(
      id: write.id,
      name: write.name,
      schemaVersion: write.schemaVersion,
      revision: project.revision + 1,
      updatedAt: DateTime.utc(2026),
      data: write.data,
      modelRevision: write.modelRevision,
      refs: write.refs,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Profiles implements ConnectionProfilePort {
  final profile = ConnectionProfile(
    id: 'profile',
    incarnationId: _generation.incarnationId,
    projectId: 'project',
    name: 'fixture',
    providerId: 'web_api',
    endpoint: Uri.parse('https://example.test/v1'),
    credential: const CredentialReference(
      id: 'opaque-vault-id',
      providerId: 'web_api',
    ),
    parameters: const {},
    revision: 2,
  );

  @override
  Future<ConnectionProfile?> getById(
    String id,
    OperationContext context,
  ) async => id == profile.id ? profile : null;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
