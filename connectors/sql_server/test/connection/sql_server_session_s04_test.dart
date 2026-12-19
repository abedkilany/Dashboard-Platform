import 'dart:async';
import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/connection/sql_server_authenticated_identity.dart';
import '../../lib/src/connection/sql_server_profile_generation_guard.dart';
import '../../lib/src/connection/sql_server_session_registry.dart';
import '../../lib/src/transport/framed_host_transport.dart';
import '../../lib/src/transport/host_frame_codec.dart';

void main() {
  test('session scope binds app principal separately from provider login', () async {
    final profile = _profile();
    final profiles = _Profiles(profile);
    final channel = _Channel();
    final transport = await FramedHostTransport.start(
      _Factory(channel),
      _context(principal: 'app-user', role: 'analyst'),
    );
    final registry = SqlServerSessionRegistry(
      generationGuard: SqlServerProfileGenerationGuard(profiles),
    );
    final session = registry.register(
      profile: profile,
      hostSessionId: 'native-session',
      identity: const SqlServerAuthenticatedIdentity(
        kind: 'sql_server_login',
        principal: 'different-db-login',
      ),
      appPrincipalId: 'app-user',
      appRoleId: 'analyst',
      transport: transport,
    );
    final unrelated = _context(principal: 'other-app-user');
    final writesBefore = channel.writes;

    await expectLater(
      registry.request(session, 'grants', const <String, Object?>{}, unrelated),
      throwsA(isA<HostTransportException>()),
    );
    expect(profiles.reads, 0);
    expect(channel.writes, writesBefore);
    expect(await registry.identityForSession(session, unrelated), isNull);
    expect(await registry.generationForSession(session, unrelated), isNull);
    expect(profiles.reads, 0);

    final current = _context(principal: 'app-user', role: 'analyst');
    expect((await registry.identityForSession(session, current))?.principal,
        'different-db-login');
    expect(await registry.generationForSession(session, current), isNotNull);
    await registry.discard(session.value);
  });
}

ConnectionProfile _profile() => ConnectionProfile(
  id: 'profile-1',
  incarnationId: '0123456789abcdef0123456789abcdef',
  projectId: 'project-1',
  name: 'Test SQL Server',
  providerId: 'sql_server',
  endpoint: Uri(scheme: 'sqlserver', host: 'localhost', port: 1433),
  credential: null,
  parameters: const <String, ConnectionParameterValue?>{},
  revision: 1,
);

OperationContext _context({required String principal, String? role}) => OperationContext(
  correlationId: 'session-test',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(seconds: 10)),
  projectId: 'project-1',
  principalId: principal,
  roleId: role,
);

final class _Profiles implements ConnectionProfilePort {
  _Profiles(this.profile);
  final ConnectionProfile profile;
  int reads = 0;
  @override
  Future<ConnectionProfile?> getById(String id, OperationContext context) async {
    reads++;
    return id == profile.id ? profile : null;
  }
  @override
  Future<ConnectionProfile> create(ConnectionProfileDraft draft, OperationContext context) =>
      throw UnimplementedError();
  @override
  Future<ConnectionProfile> replace(ConnectionProfile profile, int expectedRevision, OperationContext context) =>
      throw UnimplementedError();
  @override
  Future<List<ConnectionProfile>> list(OperationContext context) => throw UnimplementedError();
  @override
  Future<void> delete(String id, String expectedIncarnationId, int expectedRevision, OperationContext context) =>
      throw UnimplementedError();
}

final class _Factory implements ProviderHostProcessFactory {
  const _Factory(this.channel);
  final _Channel channel;
  @override
  Future<ProviderHostChannel> start() async => channel;
}

final class _Channel implements ProviderHostChannel {
  final StreamController<List<int>> _stdout = StreamController<List<int>>();
  final StreamController<List<int>> _stderr = StreamController<List<int>>();
  final StreamController<List<int>> _input = StreamController<List<int>>();
  final Completer<int> _exit = Completer<int>();
  late final IOSink _stdin = IOSink(_input.sink);
  int writes = 0;
  final HostFrameDecoder _decoder = HostFrameDecoder();
  _Channel() {
    _input.stream.listen((bytes) {
      for (final request in _decoder.add(bytes)) {
        writes++;
        _stdout.add(HostFrameCodec.encode(<String, Object?>{
          'protocolVersion': 1,
          'requestId': request['requestId'],
          'ok': true,
          'payload': <String, Object?>{'protocolVersion': 1, 'host': 'sql_server'},
        }));
      }
    });
  }
  @override
  Stream<List<int>> get stdout => _stdout.stream;
  @override
  Stream<List<int>> get stderr => _stderr.stream;
  @override
  IOSink get stdin => _stdin;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!_exit.isCompleted) _exit.complete(0);
    return true;
  }
}
