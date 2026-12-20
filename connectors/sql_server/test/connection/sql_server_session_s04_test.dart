import 'dart:async';
import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/catalog/sql_server_catalog_metadata.dart';
import '../../lib/src/connection/sql_server_authenticated_identity.dart';
import '../../lib/src/connection/sql_server_connection_client.dart';
import '../../lib/src/connection/sql_server_profile_generation_guard.dart';
import '../../lib/src/connection/sql_server_session_registry.dart';
import '../../lib/src/transport/framed_host_transport.dart';
import '../../lib/src/transport/host_frame_codec.dart';

void main() {
  test(
    'connector port decodes database, schema, and grants host pages',
    () async {
      final profile = _profile();
      final sourceId = _sourceId();
      final channel = _Channel(sourceId: sourceId);
      final context = _context(principal: 'app-user', role: 'analyst');
      final transport = await FramedHostTransport.start(
        _Factory(channel),
        context,
      );
      final profiles = _Profiles(profile);
      final guard = SqlServerProfileGenerationGuard(profiles);
      final registry = SqlServerSessionRegistry(generationGuard: guard);
      final session = registry.register(
        profile: profile,
        hostSessionId: 'native-session',
        identity: const SqlServerAuthenticatedIdentity(
          kind: 'sql_server_login',
          principal: 'db-login',
        ),
        appPrincipalId: 'app-user',
        appRoleId: 'analyst',
        transport: transport,
      );
      final client = SqlServerConnectionClient(
        generationGuard: guard,
        sessions: registry,
        hostFactory: _Factory(channel),
      );
      final databaseId = SqlServerCatalogIdentity.database(
        sourceId,
        'Warehouse',
      );
      final tableId = SqlServerCatalogIdentity.object(
        sourceId: sourceId,
        catalogName: 'Warehouse',
        schemaName: 'dbo',
        objectName: 'Orders',
      );

      final databases = await client.listDatabases(
        session,
        const PageRequest(limit: 5),
        context,
      );
      expect(databases, isA<EngineSuccess<Page<CatalogDatabase>>>());
      expect(
        (databases as EngineSuccess<Page<CatalogDatabase>>)
            .value
            .items
            .single
            .id,
        databaseId,
      );

      final schema = await client.schema(
        session,
        databaseId,
        const PageRequest(limit: 5),
        context,
      );
      expect(schema, isA<EngineSuccess<SchemaSnapshot>>());
      final snapshot = (schema as EngineSuccess<SchemaSnapshot>).value;
      expect(snapshot.tables.single.id, tableId);
      expect(
        snapshot.columns.single.id,
        SqlServerCatalogIdentity.column(objectId: tableId, name: 'Amount'),
      );
      expect(snapshot.visibility, SchemaVisibility.authorizedSubset);

      final grants = await client.grants(
        session,
        SecurityResource(kind: 'table', id: tableId),
        context,
      );
      expect(grants, isA<EngineSuccess<ObservedGrants>>());
      expect(
        (grants as EngineSuccess<ObservedGrants>).value.operations.first.state,
        PermissionState.unknown,
      );
      await registry.discard(session.value);
    },
  );

  test(
    'session scope binds app principal separately from provider login',
    () async {
      final profile = _profile();
      final profiles = _Profiles(profile);
      final channel = _Channel(sourceId: _sourceId());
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
        registry.request(
          session,
          'grants',
          const <String, Object?>{},
          unrelated,
        ),
        throwsA(isA<HostTransportException>()),
      );
      expect(profiles.reads, 0);
      expect(channel.writes, writesBefore);
      expect(await registry.identityForSession(session, unrelated), isNull);
      expect(await registry.generationForSession(session, unrelated), isNull);
      expect(profiles.reads, 0);

      final current = _context(principal: 'app-user', role: 'analyst');
      expect(
        (await registry.identityForSession(session, current))?.principal,
        'different-db-login',
      );
      expect(await registry.generationForSession(session, current), isNotNull);
      await registry.discard(session.value);
    },
  );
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

String _sourceId() =>
    'sql_server:project-1:profile-1:0123456789abcdef0123456789abcdef';

OperationContext _context({required String principal, String? role}) =>
    OperationContext(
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
  Future<ConnectionProfile?> getById(
    String id,
    OperationContext context,
  ) async {
    reads++;
    return id == profile.id ? profile : null;
  }

  @override
  Future<ConnectionProfile> create(
    ConnectionProfileDraft draft,
    OperationContext context,
  ) => throw UnimplementedError();
  @override
  Future<ConnectionProfile> replace(
    ConnectionProfile profile,
    int expectedRevision,
    OperationContext context,
  ) => throw UnimplementedError();
  @override
  Future<List<ConnectionProfile>> list(OperationContext context) =>
      throw UnimplementedError();
  @override
  Future<void> delete(
    String id,
    String expectedIncarnationId,
    int expectedRevision,
    OperationContext context,
  ) => throw UnimplementedError();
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
  // The IOSink owns this controller and closes it when the fixture exits.
  // ignore: close_sinks
  final StreamController<List<int>> _input = StreamController<List<int>>();
  final Completer<int> _exit = Completer<int>();
  late final IOSink _stdin = IOSink(_input.sink);
  int writes = 0;
  final HostFrameDecoder _decoder = HostFrameDecoder();
  _Channel({required this.sourceId}) {
    _input.stream.listen((bytes) {
      if (_exit.isCompleted) return;
      for (final request in _decoder.add(bytes)) {
        writes++;
        _stdout.add(
          HostFrameCodec.encode(<String, Object?>{
            'protocolVersion': 1,
            'requestId': request['requestId'],
            'ok': true,
            'payload': _responsePayload(request),
          }),
        );
      }
    });
  }
  final String sourceId;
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
    if (!_exit.isCompleted) {
      _exit.complete(0);
      unawaited(_stdin.close());
      unawaited(_stdout.close());
      unawaited(_stderr.close());
    }
    return true;
  }

  Map<String, Object?> _responsePayload(Map<String, Object?> request) {
    switch (request['operation']) {
      case 'hello':
        return <String, Object?>{'protocolVersion': 1, 'host': 'sql_server'};
      case 'listDatabases':
        return <String, Object?>{
          'items': <Object?>[
            <String, Object?>{
              'id': SqlServerCatalogIdentity.database(sourceId, 'Warehouse'),
              'name': 'Warehouse',
              'providerMetadata': <String, Object?>{'visibility': 'accessible'},
            },
          ],
          'nextCursor': null,
        };
      case 'schema':
        final databaseId = SqlServerCatalogIdentity.database(
          sourceId,
          'Warehouse',
        );
        final tableId = SqlServerCatalogIdentity.object(
          sourceId: sourceId,
          catalogName: 'Warehouse',
          schemaName: 'dbo',
          objectName: 'Orders',
        );
        final column = <String, Object?>{
          'id': SqlServerCatalogIdentity.column(
            objectId: tableId,
            name: 'Amount',
          ),
          'physicalName': 'Amount',
          'logicalType': 'integer',
          'providerType': 'int',
          'nullable': false,
          'precision': 10,
          'scale': 0,
          'ordinal': 1,
        };
        return <String, Object?>{
          'schemaVersion': 2,
          'sourceId': sourceId,
          'databaseId': databaseId,
          'revision': 1,
          'fingerprint': 'sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          'visibility': 'authorizedSubset',
          'tables': <Object?>[
            <String, Object?>{
              'id': tableId,
              'physicalName': 'Orders',
              'catalogName': 'Warehouse',
              'schemaName': 'dbo',
              'objectKind': 'table',
              'columns': <Object?>[column],
            },
          ],
          'columns': <Object?>[column],
          'keys': <Object?>[],
          'nextCursor': null,
        };
      case 'grants':
        final resource =
            (request['payload']! as Map<String, Object?>)['resource']!
                as Map<String, Object?>;
        return <String, Object?>{
          'schemaVersion': 1,
          'resource': resource,
          'operations': <Object?>[
            for (final operation in const [
              'preview.read',
              'query.read',
              'import.read',
            ])
              <String, Object?>{'operation': operation, 'state': 'unknown'},
          ],
          'evidence': <Object?>[
            for (final operation in const [
              'preview.read',
              'query.read',
              'import.read',
            ])
              <String, Object?>{
                'kind': 'grant:$operation',
                'reference':
                    'sqlserver:0123456789abcdef0123456789abcdef01234567',
                'observedAt': DateTime.utc(2026).toIso8601String(),
              },
          ],
        };
      case 'cancel':
      case 'close':
        return <String, Object?>{};
      default:
        return <String, Object?>{};
    }
  }
}
