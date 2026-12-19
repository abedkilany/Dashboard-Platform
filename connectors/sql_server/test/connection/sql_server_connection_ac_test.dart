library sql_server_connection_ac_test;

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
import '../../lib/src/transport/sql_server_execute_transport.dart';

part 'sql_server_connection_fixtures.dart';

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

    test('TLS exception stays disabled without a trusted consent port', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final result = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
        requestCertificatePin: true,
      );
      expect(result, isA<EngineFailed<SessionRef>>());
      expect((result as EngineFailed<SessionRef>).failure.code, 'tls_consent_unavailable');
      expect(host.starts, 0);
    });

    test('trusted scoped consent supplies one certificate pin without trust bypass', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(
        profile,
        host,
        tlsCertificateConsent: _FixtureTlsCertificateConsent(profile),
      );
      final result = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
        requestCertificatePin: true,
      );
      expect(result, isA<EngineSuccess<SessionRef>>());
      final payload = host.channel.requests
          .singleWhere((r) => r['operation'] == 'connect')['payload']!
          as Map<String, Object?>;
      expect(payload['trustServerCertificate'], isFalse);
      expect(payload['certificatePin'], isA<Map<String, Object?>>());
      final pin = payload['certificatePin']! as Map<String, Object?>;
      expect(pin.keys.toSet(), {'consentId', 'sha256', 'certificateDerBase64', 'expiresAt'});
      await setup.sessions.close((result as EngineSuccess<SessionRef>).value, _context());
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

    test('cancellation sends a request-scoped host cancel before closing', () async {
      final host = _FixtureHostFactory(noResponseOperation: 'listDatabases');
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final cancellation = CancellationToken();
      final pending = setup.sessions.request(
        connected.value,
        'listDatabases',
        const {'page': {'limit': 10, 'cursor': null}},
        _context(cancellation: cancellation),
      );
      await host.channel.operationSeen.future;
      cancellation.cancel();
      await expectLater(pending, throwsA(isA<OperationCancelled>()));
      final cancel = host.channel.requests.singleWhere((r) => r['operation'] == 'cancel');
      final payload = cancel['payload']! as Map<String, Object?>;
      expect(payload['sessionId'], 'fixture-host-session');
      expect(payload['targetRequestId'], isA<String>());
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

    test('execute fails closed when no registered-plan resolver is injected', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(profile, host);
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final context = _executeContext();
      final result = await setup.client
          .execute(connected.value, _authorizedPlan(), context)
          .toList();
      expect(result.single, isA<EngineFailed<QueryBatch>>());
      expect(host.channel.requests.any((request) => request['operation'] == 'execute'), isFalse);
    });

    test('execute rejects a binder supplied native session ID before I/O', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(
        profile,
        host,
        resolveExecuteFrame: (session, plan, page, context) async =>
            EngineResult<ContractPayload>.success(
              _executeFrame(context, includeSessionId: true),
            ),
      );
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final result = await setup.client
          .execute(connected.value, _authorizedPlan(), _executeContext())
          .toList();
      expect(result.single, isA<EngineFailed<QueryBatch>>());
      expect(host.channel.requests.any((request) => request['operation'] == 'execute'), isFalse);
    });

    test('execute rejects forged table grant scope before native I/O', () async {
      final host = _FixtureHostFactory();
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(
        profile,
        host,
        resolveExecuteFrame: (session, plan, page, context) async =>
            EngineResult<ContractPayload>.success(
              _executeFrame(context, foreignGrant: true),
            ),
      );
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final result = await setup.client
          .execute(connected.value, _authorizedPlan(), _executeContext())
          .toList();
      expect(result.single, isA<EngineFailed<QueryBatch>>());
      expect(host.channel.requests.any((request) => request['operation'] == 'execute'), isFalse);
    });

    test('execute inserts connector-owned session and decodes a typed page', () async {
      final host = _FixtureHostFactory(
        executeResponse: _executeResponse(),
      );
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(
        profile,
        host,
        resolveExecuteFrame: (session, plan, page, context) async =>
            EngineResult<ContractPayload>.success(_executeFrame(context)),
      );
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final result = await setup.client
          .execute(connected.value, _authorizedPlan(), _executeContext())
          .toList();
      expect(result.single, isA<EngineSuccess<QueryBatch>>());
      final batch = (result.single as EngineSuccess<QueryBatch>).value;
      expect(batch.rows.single.single, isA<IntegerValue>());
      expect((batch.rows.single.single as IntegerValue).value, 42);
      final request = host.channel.requests.singleWhere(
        (item) => item['operation'] == 'execute',
      );
      expect(request['requestId'], 'fixture-request');
      expect((request['payload']! as Map<String, Object?>)['sessionId'],
          'fixture-host-session');
    });

    test('execute rejects oversized or mismatched host pages', () async {
      for (final response in <Map<String, Object?>>[
        _executeResponse(rowCount: 2),
        _executeResponse(columnId: '${_columnId()}_forged'),
        _executeResponse(partial: true),
      ]) {
        final host = _FixtureHostFactory(executeResponse: response);
        final profile = _profile(host: 'localhost');
        final setup = _FixtureSetup(
          profile,
          host,
          resolveExecuteFrame: (session, plan, page, context) async =>
              EngineResult<ContractPayload>.success(
            _executeFrame(context, pageLimit: page.limit),
          ),
        );
        final connected = await setup.client.connect(
          profile,
          SecretMaterial(utf8.encode('fixture-password')),
          _context(),
        ) as EngineSuccess<SessionRef>;
        final result = await setup.client
            .execute(
              connected.value,
              _authorizedPlan(),
              _executeContext(),
              page: const PageRequest(limit: 1),
            )
            .toList();
        expect(result.single, isA<EngineFailed<QueryBatch>>());
        expect(host.channel.requests.any((request) => request['operation'] == 'execute'), isTrue);
      }
    });

    test('execute preserves a short final capped page as partial', () async {
      final host = _FixtureHostFactory(executeResponse: _executeResponse(
        rowCount: 1,
        partial: true,
        warnings: const <String>['query_limit_reached'],
      ));
      final profile = _profile(host: 'localhost');
      final setup = _FixtureSetup(
        profile,
        host,
        resolveExecuteFrame: (session, plan, page, context) async =>
            EngineResult<ContractPayload>.success(
          _executeFrame(context, pageLimit: page.limit),
        ),
      );
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final result = await setup.client.execute(
        connected.value,
        _authorizedPlan(),
        _executeContext(),
        page: const PageRequest(limit: 3),
      ).toList();
      expect(result.single, isA<EngineSuccess<QueryBatch>>());
      final batch = (result.single as EngineSuccess<QueryBatch>).value;
      expect(batch.partial, isTrue);
      expect(batch.continuation, isNull);
      expect(batch.rows, hasLength(1));
    });

    test('execute suppresses the page if authority changes after I/O', () async {
      final host = _FixtureHostFactory(executeResponse: _executeResponse());
      final profile = _profile(host: 'localhost');
      var calls = 0;
      final setup = _FixtureSetup(
        profile,
        host,
        resolveExecuteFrame: (session, plan, page, context) async {
          calls++;
          if (calls == 3) {
            return const EngineResult<ContractPayload>.failure(EngineFailure(
              code: 'grant_changed',
              message: 'Authorization changed.',
            ));
          }
          return EngineResult<ContractPayload>.success(_executeFrame(context));
        },
      );
      final connected = await setup.client.connect(
        profile,
        SecretMaterial(utf8.encode('fixture-password')),
        _context(),
      ) as EngineSuccess<SessionRef>;
      final result = await setup.client
          .execute(connected.value, _authorizedPlan(), _executeContext())
          .toList();
      expect(result.single, isA<EngineFailed<QueryBatch>>());
      expect(host.channel.requests.any((request) => request['operation'] == 'execute'), isTrue);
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
