import 'package:dashboard_app/bootstrap/project_relational_source.dart';
import 'package:dashboard_app/bootstrap/sources/project_source_bundle.dart';
import 'package:dashboard_app/bootstrap/sources/project_source_registry.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'source-only boot can list and close without a selected source',
    () async {
      final bundle = ProjectSourceBundle.compose(
        storage: _UnusedStorage(),
        profiles: _Profiles(_profiles()),
        vault: _UnusedVault(),
        privacy: _Privacy(),
        authorizeRelationalSnapshot: (_, _, _, _, _, _) async => false,
        authorizeRelationalCatalog: (_, _, _) async => false,
        relationalHostExecutablePath: 'relational-host.exe',
        authorizeApiPolicyWrite: (_, _) async => false,
        authorizeApiCredential: (_, _, _) async => false,
        authorizeSqliteSnapshot: (_, _, _, _) async => false,
      );

      final sources = await bundle.registry.list(_context(const []));

      expect(sources, hasLength(4));
      bundle.close();
      await expectLater(
        bundle.registry.list(_context(const [])),
        throwsStateError,
      );
    },
  );

  test('lists independent project sources and narrows one-shot operations', () async {
    final profiles = _Profiles(_profiles());
    final seenScopes = <List<String>>[];
    final seenCredentials = <String>[];
    final privacy = _Privacy();
    final bundle = ProjectSourceBundle.compose(
      storage: _UnusedStorage(),
      profiles: profiles,
      vault: _UnusedVault(),
      privacy: privacy,
      authorizeRelationalSnapshot: (generation, credential, _, _, _, context) async {
        seenCredentials.add(
          '${generation.sourceId}:${context.sourceScope.single}:${credential.id}',
        );
        return false;
      },
      authorizeRelationalCatalog: (_, _, context) async {
        seenScopes.add(List<String>.of(context.sourceScope));
        return false;
      },
      relationalHostExecutablePath: 'relational-host.exe',
      authorizeApiPolicyWrite: (_, _) async => false,
      authorizeApiCredential: (_, _, _) async => false,
      authorizeSqliteSnapshot: (_, _, _, _) async => false,
    );
    final sources = await bundle.registry.list(_context(_sourceIds()));

    expect(sources.map((source) => source.providerId).toSet(), {
      'postgresql',
      'mysql',
      'web_api',
      'sqlite',
    });
    final postgres = sources.singleWhere(
      (source) => source.providerId == 'postgresql',
    );
    final mysql = sources.singleWhere((source) => source.providerId == 'mysql');
    // Listing project metadata is not authority to expand an operation.
    expect(
      await bundle.registry.sourceContext(
        mysql,
        _context([postgres.sourceId]),
      ),
      isNull,
    );
    expect(
      await bundle.registry.sourceContext(postgres, _context(const [])),
      isNull,
    );
    for (final source in [postgres, mysql]) {
      final scoped = await bundle.registry.sourceContext(
        source,
        _context(_sourceIds()),
      );
      expect(scoped, isNotNull);
      final result = await bundle.registry.relationalCatalog(
        source: source,
        schema: 'public',
        context: scoped!,
      );
      expect(result, isA<EngineFailed<RelationalCatalogPage>>());
    }
    expect(seenScopes, [
      [postgres.sourceId],
      [mysql.sourceId],
    ]);
    for (final source in [postgres, mysql]) {
      final scoped = await bundle.registry.sourceContext(
        source,
        _context(_sourceIds()),
      );
      expect(scoped, isNotNull);
      final result = await bundle.registry.relationalSample(
        source: source,
        schema: 'public',
        table: 'orders',
        projection: const ['id'],
        context: scoped!,
      );
      expect(result, isA<EngineFailed<QueryBatch>>());
    }
    expect(seenCredentials, [
      '${postgres.sourceId}:${postgres.sourceId}:credential-postgresql',
      '${mysql.sourceId}:${mysql.sourceId}:credential-mysql',
    ]);
    bundle.close();
    await expectLater(
      bundle.registry.list(_context(_sourceIds())),
      throwsStateError,
    );
  });
}

List<ConnectionProfile> _profiles() => [
  for (final provider in ['postgresql', 'mysql', 'web_api', 'sqlite'])
    ConnectionProfile(
      id: 'profile-$provider',
      incarnationId: '0123456789abcdef0123456789abcdef',
      projectId: 'project-1',
      name: provider,
      providerId: provider,
      endpoint: provider == 'sqlite'
          ? Uri.file('/tmp/local.db')
          : Uri.parse('https://example.test'),
      database: 'db',
      credential: provider == 'sqlite'
          ? null
          : CredentialReference(
              id: 'credential-$provider',
              providerId: provider,
            ),
      parameters: const {},
      revision: 1,
    ),
];

List<String> _sourceIds() => [
  for (final profile in _profiles())
    ProjectSourceRegistry.stableSourceId(profile),
];

OperationContext _context(List<String> sources) => OperationContext(
  correlationId: 'source-registry-test',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'principal-1',
  roleId: 'role-1',
  sourceScope: sources,
);

final class _Profiles implements ConnectionProfilePort {
  _Profiles(this.values);
  final List<ConnectionProfile> values;

  @override
  Future<List<ConnectionProfile>> list(OperationContext context) async =>
      values;

  @override
  Future<ConnectionProfile?> getById(
    String id,
    OperationContext context,
  ) async {
    for (final profile in values) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Privacy implements SourcePrivacyAuthority {
  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async => SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'dashboard',
    audienceId: context.roleId!,
    evidenceId: 'evidence-${generation.sourceId}',
  );

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async => SourcePrivacyAuthorization(
    state: context.sourceScope.single == stamp.generation.sourceId
        ? SourcePrivacyAuthorizationState.granted
        : SourcePrivacyAuthorizationState.denied,
    evidenceId: stamp.evidenceId,
    policyRevision: stamp.policyRevision,
  );
}

final class _UnusedStorage implements StoragePort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _UnusedVault implements CredentialVaultPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
