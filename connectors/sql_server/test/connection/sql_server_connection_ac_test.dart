import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/connection/sql_server_connection_client.dart';
import '../../lib/src/connection/sql_server_profile_generation_guard.dart';
import '../../lib/src/connection/sql_server_session_registry.dart';
import '../../lib/src/transport/framed_host_transport.dart';
import '../../lib/src/transport/host_frame_codec.dart';

void main() {
  group('SQL Server connection AC contracts', () {
    test('AC-F001 local SQL/password connection uses private IPC and typed identity', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final result = await setup.client.connect(profile, SecretMaterial(utf8.encode('fixture-password')), _context());
      expect(result, isA<EngineSuccess<SessionRef>>());
      final payload = host.channel.requests.singleWhere((r) => r['operation'] == 'connect')['payload']! as Map<String, Object?>;
      expect(payload['host'], 'localhost');
      expect(payload['encrypt'], isTrue);
      expect(payload['trustServerCertificate'], isFalse);
      expect(payload['credentialBytesBase64'], base64Encode(utf8.encode('fixture-password')));
      final session = (result as EngineSuccess<SessionRef>).value;
      expect(await setup.sessions.generationForSession(session, _context()), isA<SourceGenerationStamp>());
      expect((await setup.sessions.identityForSession(session, _context()))?.principal, 'fixture-user');
      await setup.sessions.close(session, _context());
    });

    test('AC-F002 remote connection requires validated TLS by default', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'db.example.invalid');
      final setup = _FixtureSetup(profile, host);
      final result = await setup.client.connect(profile, SecretMaterial(utf8.encode('fixture-password')), _context());
      expect(result, isA<EngineSuccess<SessionRef>>());
      final payload = host.channel.requests.singleWhere((r) => r['operation'] == 'connect')['payload']! as Map<String, Object?>;
      expect(payload['encrypt'], isTrue);
      expect(payload['trustServerCertificate'], isFalse);
    });

    test('invalid credentials return a redacted typed denial', () async {
      final host = _FixtureHostFactory(rejectCredentials: true);
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final result = await setup.client.connect(profile, SecretMaterial(utf8.encode('never-log-this')), _context());
      expect(result, isA<EngineFailed<SessionRef>>());
      final failure = (result as EngineFailed<SessionRef>).failure;
      expect(failure.code, 'authentication_denied');
      expect(failure.message, isNot(contains('never-log-this')));
    });

    test('TLS exception stays disabled pending shared consent audit hook', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final result = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
        tlsConsent: SqlServerTlsExceptionConsent(
          projectId: profile.projectId,
          profileId: profile.id,
          incarnationId: profile.incarnationId,
          profileRevision: profile.revision,
          reason: 'fixture certificate exception',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(minutes: 1)),
        ),
      );
      expect(result, isA<EngineFailed<SessionRef>>());
      expect((result as EngineFailed<SessionRef>).failure.code, 'tls_consent_unavailable');
      expect(host.starts, 0);
    });

    test('cancellation during connect closes the private host', () async {
      final host = _FixtureHostFactory(noConnectResponse: true);
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final cancellation = CancellationToken();
      final pending = setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(cancellation: cancellation),
      );
      await host.channel.connectSeen.future;
      cancellation.cancel();
      final result = await pending;
      expect(result, isA<EngineFailed<SessionRef>>());
      expect((result as EngineFailed<SessionRef>).failure.code, 'operation_cancelled');
      expect(host.channel.killed, isTrue);
    });

    test('deadline during connect closes the private host', () async {
      final host = _FixtureHostFactory(noConnectResponse: true);
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final result = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(timeout: const Duration(milliseconds: 80)),
      );
      expect(result, isA<EngineFailed<SessionRef>>());
      expect((result as EngineFailed<SessionRef>).failure.code, 'operation_timeout');
      expect(host.channel.killed, isTrue);
    });

    test('close removes the session and terminates its host', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final closed = await setup.sessions.close(connected.value, _context());
      expect(closed, isA<EngineSuccess<void>>());
      expect(host.channel.requests.any((r) => r['operation'] == 'close'), isTrue);
      expect(host.channel.killed, isTrue);
      expect(await setup.sessions.generationForSession(connected.value, _context()), isNull);
    });

    test('provider request rejects raw SQL payloads', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final sentBefore = host.channel.requests.length;
      await expectLater(
        setup.sessions.request(
          connected.value,
          'execute',
          const {'authorizedPlan': {'raw_sql': 'SELECT 1'}},
          _context(),
        ),
        throwsA(isA<HostTransportException>()),
      );
      expect(host.channel.requests.length, sentBefore);
      await setup.sessions.close(connected.value, _context());
    });

    test('stale profile generation fails result handoff', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final connected = await setup.client.connect(profile, SecretMaterial(utf8.encode('fixture-password')), _context()) as EngineSuccess<SessionRef>;
      setup.profiles.current = _profile(host: 'localhost', revision: 2);
      expect(await setup.sessions.generationForSession(connected.value, _context()), isNull);
    });
  });
}

ConnectionProfile _profile({required String host, int revision = 1}) => ConnectionProfile(
  id: 'fixture-profile',
  incarnationId: '0123456789abcdef0123456789abcdef',
  projectId: 'fixture-project',
  name: 'Fixture SQL Server',
  providerId: sqlServerProviderId,
  endpoint: Uri(scheme: 'sqlserver', host: host, port: 1433),
  credential: const CredentialReference(id: 'fixture-vault-ref', providerId: sqlServerProviderId),
  parameters: const {
    'authMode': TextParameterValue(sqlPasswordAuthMode),
    'username': TextParameterValue('fixture-user'),
  },
  revision: revision,
);

OperationContext _context({CancellationToken? cancellation, Duration timeout = const Duration(seconds: 10)}) => OperationContext(
  correlationId: 'fixture-request',
  cancellation: cancellation ?? CancellationToken(),
  deadline: DateTime.now().toUtc().add(timeout),
  projectId: 'fixture-project',
);


final class _FixtureSetup {
  _FixtureSetup(ConnectionProfile profile, this.host) {
    profiles = _FixtureProfiles(profile);
    generationGuard = SqlServerProfileGenerationGuard(profiles);
    sessions = SqlServerSessionRegistry(generationGuard: generationGuard);
    client = SqlServerConnectionClient(
      generationGuard: generationGuard,
      sessions: sessions,
      hostFactory: host,
    );
  }
  final _FixtureHostFactory host;
  late final _FixtureProfiles profiles;
  late final SqlServerProfileGenerationGuard generationGuard;
  late final SqlServerSessionRegistry sessions;
  late final SqlServerConnectionClient client;
}

final class _FixtureProfiles implements ConnectionProfilePort {
  _FixtureProfiles(this.current);
  ConnectionProfile current;
  @override
  Future<ConnectionProfile?> getById(String id, OperationContext context) async => id == current.id ? current : null;
  @override
  Future<ConnectionProfile> create(ConnectionProfileDraft draft, OperationContext context) => throw UnimplementedError();
  @override
  Future<ConnectionProfile> replace(ConnectionProfile profile, int expectedRevision, OperationContext context) => throw UnimplementedError();
  @override
  Future<List<ConnectionProfile>> list(OperationContext context) async => [current];
  @override
  Future<void> delete(String id, String expectedIncarnationId, int expectedRevision, OperationContext context) => throw UnimplementedError();
}

final class _FixtureHostFactory implements ProviderHostProcessFactory {
  _FixtureHostFactory({this.rejectCredentials = false, this.noConnectResponse = false})
      : channel = _FixtureHostChannel(rejectCredentials: rejectCredentials, noConnectResponse: noConnectResponse);
  final bool rejectCredentials;
  final bool noConnectResponse;
  final _FixtureHostChannel channel;
  int starts = 0;
  @override
  Future<ProviderHostChannel> start() async { starts++; return channel; }
}

final class _FixtureHostChannel implements ProviderHostChannel {
  _FixtureHostChannel({required this.rejectCredentials, required this.noConnectResponse}) {
    stdin = IOSink(_input.sink);
    _input.stream.listen((bytes) {
      for (final request in _decoder.add(bytes)) {
        requests.add(request);
        if (request['operation'] == 'connect' && !connectSeen.isCompleted) connectSeen.complete();
        final operation = request['operation'];
        final id = request['requestId']! as String;
        final Object? payload = switch (operation) {
          'hello' => {'protocolVersion': 1, 'host': 'sql_server'},
          'connect' when rejectCredentials => null,
          'connect' => {
            'sessionId': 'fixture-host-session',
            'identityScope': {'kind': 'sql_server_login', 'principal': 'fixture-user'},
          },
          _ => <String, Object?>{},
        };
        final failed = operation == 'connect' && rejectCredentials;
        if (operation == 'connect' && noConnectResponse && !failed) continue;
        _output.add(HostFrameCodec.encode({
          'protocolVersion': 1,
          'requestId': id,
          'ok': !failed,
          if (failed) 'error': {'code': 'authentication_denied', 'retryable': false},
          if (!failed) 'payload': payload,
        }));
      }
    });
  }
  final bool rejectCredentials;
  final bool noConnectResponse;
  final Completer<void> connectSeen = Completer<void>();
  bool killed = false;
  final StreamController<List<int>> _output = StreamController<List<int>>();
  final StreamController<List<int>> _errors = StreamController<List<int>>();
  final StreamController<List<int>> _input = StreamController<List<int>>();
  final HostFrameDecoder _decoder = HostFrameDecoder();
  final List<Map<String, Object?>> requests = [];
  late final IOSink stdin;
  final Completer<int> _exit = Completer<int>();
  @override Stream<List<int>> get stdout => _output.stream;
  @override Stream<List<int>> get stderr => _errors.stream;
  @override Future<int> get exitCode => _exit.future;
  @override bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!_exit.isCompleted) _exit.complete(-1);
    return true;
  }
}
