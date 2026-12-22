import 'package:dashboard_app/bootstrap/sources/project_sql_server_session_pool.dart';
import 'package:dashboard_connector_sql_server/sql_server.dart';
import 'package:test/test.dart';

void main() {
  test('cannot connect outside the authenticated source scope', () async {
    final lifecycle = _Lifecycle();
    final vault = _Vault();
    final pool = ProjectSqlServerSessionPool(
      lifecycle: lifecycle,
      profiles: _Profiles([_profile('two')]),
      vault: vault,
    );
    expect(await pool.connect('two', _context(sources: const [])), isNull);
    expect(vault.readIds, isEmpty);
    expect(lifecycle.connectedProfiles, isEmpty);
  });

  test(
    'isolates SQL profiles and closes only the generation that changed',
    () async {
      final profiles = _Profiles([
        _profile('one'),
        _profile('two'),
        _profile('three'),
      ]);
      final lifecycle = _Lifecycle();
      final initial = _binding(profiles.values.first, 'session-one');
      lifecycle.generations[initial.session.value] = initial.generation;
      final vault = _Vault();
      final pool = ProjectSqlServerSessionPool(
        lifecycle: lifecycle,
        profiles: profiles,
        vault: vault,
        initial: initial,
      );
      final connected = await pool.connect('two', _context());
      final third = await pool.connect('three', _context());

      expect(connected, isNotNull);
      expect(third, isNotNull);
      expect(lifecycle.connectedProfiles, ['two', 'three']);
      expect(vault.readIds, ['credential-two', 'credential-three']);
      expect(vault.materials.every((material) => material.isDisposed), isTrue);
      expect(await pool.current('one', _context()), same(initial));
      expect(await pool.current('two', _context()), same(connected));
      expect(await pool.current('three', _context()), same(third));

      profiles.values[1] = _profile('two', revision: 2);
      lifecycle.closeFailure = true;
      expect(await pool.current('two', _context()), isNull);
      expect(lifecycle.closedSessions, [connected!.session.value]);
      expect(lifecycle.invalidatedSessions, [connected.session.value]);
      expect(await pool.current('one', _context()), same(initial));
      expect(await pool.current('three', _context()), same(third));

      await pool.closeAll(() => _context());
      expect(lifecycle.closedSessions, [
        connected.session.value,
        'session-one',
        third!.session.value,
      ]);
      expect(lifecycle.invalidatedSessions, [
        connected.session.value,
        'session-one',
        third.session.value,
      ]);
    },
  );

  test(
    'requires profile-specific TLS consent before reading its credential',
    () async {
      final profile = _profile('two');
      final profiles = _Profiles([profile]);
      final lifecycle = _Lifecycle()..approveTls = false;
      final vault = _Vault();
      final pool = ProjectSqlServerSessionPool(
        lifecycle: lifecycle,
        profiles: profiles,
        vault: vault,
        initial: _binding(_profile('one'), 'session-one'),
        requestTlsConsent: (candidate, context) async =>
            _consent(candidate, context),
      );

      expect(await pool.connect('two', _context()), isNull);
      expect(vault.readIds, isEmpty);
      expect(lifecycle.connectedProfiles, isEmpty);

      lifecycle.approveTls = true;
      expect(await pool.connect('two', _context()), isNotNull);
      expect(vault.readIds, ['credential-two']);
      expect(vault.materials.single.isDisposed, isTrue);
      expect(lifecycle.connectedProfiles, ['two']);
      expect(lifecycle.pinRequests, [true]);
    },
  );

  test(
    'closes sessions instead of reusing them after principal or role drift',
    () async {
      final profiles = _Profiles([_profile('one'), _profile('two')]);
      final lifecycle = _Lifecycle();
      final initial = _binding(profiles.values.first, 'session-one');
      lifecycle.generations[initial.session.value] = initial.generation;
      final pool = ProjectSqlServerSessionPool(
        lifecycle: lifecycle,
        profiles: profiles,
        vault: _Vault(),
        initial: initial,
      );
      final connected = await pool.connect('two', _context());
      expect(connected, isNotNull);

      expect(await pool.current('two', _context(principal: 'other')), isNull);
      expect(lifecycle.closedSessions, [connected!.session.value]);
      expect(await pool.current('one', _context()), same(initial));

      final second = await pool.connect('two', _context());
      expect(second, isNotNull);
      expect(await pool.current('two', _context(role: 'viewer')), isNull);
      expect(lifecycle.closedSessions, [
        connected.session.value,
        second!.session.value,
      ]);
    },
  );
}

ConnectionProfile _profile(String id, {int revision = 1}) => ConnectionProfile(
  id: id,
  incarnationId: id == 'one'
      ? '11111111111111111111111111111111'
      : '22222222222222222222222222222222',
  projectId: 'project-1',
  name: 'SQL $id',
  providerId: 'sql_server',
  endpoint: Uri.parse('sqlserver://$id.example.test:1433'),
  database: 'warehouse',
  credential: CredentialReference(
    id: 'credential-$id',
    providerId: 'sql_server',
  ),
  parameters: const {},
  revision: revision,
);

ProjectSqlServerBinding _binding(ConnectionProfile profile, String sessionId) {
  final sourceId =
      'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}';
  return ProjectSqlServerBinding(
    profile: profile,
    principalId: 'principal-1',
    roleId: 'role-1',
    sourceId: sourceId,
    generation: SourceGenerationStamp(
      projectId: profile.projectId,
      profileId: profile.id,
      incarnationId: profile.incarnationId,
      profileRevision: profile.revision,
      sourceId: sourceId,
    ),
    session: SessionRef(sessionId),
  );
}

OperationContext _context({
  String principal = 'principal-1',
  String role = 'role-1',
  List<String>? sources,
}) => OperationContext(
  correlationId: 'sql-pool-test',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: principal,
  roleId: role,
  sourceScope: sources ?? const [
    'sql_server:project-1:one:11111111111111111111111111111111',
    'sql_server:project-1:two:22222222222222222222222222222222',
    'sql_server:project-1:three:22222222222222222222222222222222',
  ],
);

SqlServerTlsExceptionConsent _consent(
  ConnectionProfile profile,
  OperationContext context,
) {
  final now = DateTime.now().toUtc();
  return SqlServerTlsExceptionConsent(
    pin: TlsCertificatePin(
      consentId: 'consent-${profile.id}',
      generation: SourceGenerationStamp(
        projectId: profile.projectId,
        profileId: profile.id,
        incarnationId: profile.incarnationId,
        profileRevision: profile.revision,
        sourceId:
            'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}',
      ),
      principalId: context.principalId!,
      host: profile.endpoint.host,
      port: profile.endpoint.port,
      sha256: List<String>.filled(64, 'a').join(),
      certificateDer: const [1, 2, 3],
      approvedAt: now,
      expiresAt: now.add(const Duration(minutes: 1)),
    ),
    reasonCode: 'test-approved',
  );
}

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

final class _Vault implements CredentialVaultPort {
  final List<String> readIds = [];
  final List<SecretMaterial> materials = [];

  @override
  Future<SecretMaterial?> read(
    CredentialReference reference,
    OperationContext context,
  ) async {
    readIds.add(reference.id);
    final material = SecretMaterial([1, 2, 3]);
    materials.add(material);
    return material;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Lifecycle implements ProjectSqlServerSessionLifecycle {
  final Map<String, SourceGenerationStamp> generations = {};
  final List<String> connectedProfiles = [];
  final List<String> closedSessions = [];
  final List<String> invalidatedSessions = [];
  final List<bool> pinRequests = [];
  bool approveTls = true;
  bool closeFailure = false;
  int nextSession = 0;

  @override
  Future<EngineResult<SessionRef>> connect(
    ConnectionProfile profile,
    SecretMaterial? secret,
    OperationContext context, {
    required bool requestCertificatePin,
  }) async {
    connectedProfiles.add(profile.id);
    pinRequests.add(requestCertificatePin);
    final session = SessionRef('session-${++nextSession}');
    generations[session.value] = _binding(profile, session.value).generation;
    return EngineResult<SessionRef>.success(session);
  }

  @override
  Future<SourceGenerationStamp?> generationForSession(
    SessionRef session,
    OperationContext context,
  ) async => generations[session.value];

  @override
  Future<EngineResult<void>> closeSession(
    SessionRef session,
    OperationContext context,
  ) async {
    closedSessions.add(session.value);
    generations.remove(session.value);
    if (closeFailure) {
      return const EngineResult<void>.failure(
        EngineFailure(
          code: 'provider_close_failed',
          message: 'Session transport was discarded after close failure.',
        ),
      );
    }
    return const EngineResult<void>.success(null);
  }

  @override
  bool approveTlsConsent(
    ConnectionProfile profile,
    SqlServerTlsExceptionConsent consent,
    OperationContext context,
  ) => approveTls;

  @override
  void invalidateSession(
    ProjectSqlServerBinding binding,
    OperationContext context,
  ) => invalidatedSessions.add(binding.session.value);
}
