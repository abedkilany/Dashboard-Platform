part of sql_server_connection_ac_test;

ConnectionProfile _profile({required String host, int revision = 1}) =>
    ConnectionProfile(
      id: 'fixture-profile',
      incarnationId: '0123456789abcdef0123456789abcdef',
      projectId: 'fixture-project',
      name: 'Fixture SQL Server',
      providerId: sqlServerProviderId,
      endpoint: Uri(scheme: 'sqlserver', host: host, port: 1433),
      credential: const CredentialReference(
        id: 'fixture-vault-ref',
        providerId: sqlServerProviderId,
      ),
      parameters: const {
        'authMode': TextParameterValue(sqlPasswordAuthMode),
        'username': TextParameterValue('fixture-user'),
      },
      revision: revision,
    );

OperationContext _context({
  CancellationToken? cancellation,
  Duration timeout = const Duration(seconds: 10),
  List<String> sourceScope = const <String>[],
  String? principalId = 'app-principal-fixture',
  int? modelRevision,
  ExecutionBudget? budget,
}) => OperationContext(
  correlationId: 'fixture-request',
  cancellation: cancellation ?? CancellationToken(),
  deadline: DateTime.now().toUtc().add(timeout),
  projectId: 'fixture-project',
  principalId: principalId,
  sourceScope: sourceScope,
  modelRevision: modelRevision,
  budget: budget,
);

String _sourceId() =>
    'sql_server:fixture-project:fixture-profile:0123456789abcdef0123456789abcdef';

String _part(String value) =>
    base64Url.encode(utf8.encode(value)).replaceAll('=', '');

String _tableId() =>
    'sqlserver:v1:object:${_part(_sourceId())}:${_part('FixtureDb')}:${_part('dbo')}:${_part('Orders')}';

String _columnId() =>
    'sqlserver:v1:column:${_part(_tableId())}:${_part('Amount')}';

String _databaseId() =>
    'sqlserver:v1:database:${_part(_sourceId())}:${_part('FixtureDb')}';

OperationContext _executeContext() => _context(
  sourceScope: <String>[_sourceId()],
  principalId: 'app-principal-fixture',
  modelRevision: 1,
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: 900000,
    timeout: Duration(seconds: 10),
    maxConcurrency: 1,
  ),
);

AuthorizedPlan _authorizedPlan() => AuthorizedPlan(
  schemaVersion: 2,
  fields: const <String, Object?>{'authorizationRef': 'opaque-plan-ref'},
);

ContractPayload _executeFrame(
  OperationContext context, {
  bool includeSessionId = false,
  bool foreignGrant = false,
  int pageLimit = 10,
}) {
  final payload = <String, Object?>{
    'planVersion': 2,
    'planId': 'plan-fixture',
    'modelRevision': context.modelRevision,
    'schema': <String, Object?>{
      'databaseId': _databaseId(),
      'revision': 1,
      'fingerprint': 'sha256:${List<String>.filled(64, 'a').join()}',
    },
    'ast': <String, Object?>{
      'op': 'project',
      'input': <String, Object?>{'op': 'scan', 'tableId': _tableId()},
      'columns': <String>[_columnId()],
    },
    'parameters': <Object?>[],
    'projection': <String>[_columnId()],
    'order': <Object?>[],
    'limit': 10,
    'budget': <String, Object?>{
      'maxRows': 10,
      'maxBytes': 900000,
      'timeoutMs': 10000,
    },
    'deadlineUtc': context.deadlineUtc.toIso8601String(),
    'grantScopes': <Object?>[
      <String, Object?>{
        'resource': <String, Object?>{
          'kind': 'table',
          'id': foreignGrant ? _tableId() + '_forged' : _tableId(),
        },
        'operations': <String>['query.read'],
        'policyRevision': 1,
        'grantRevision': 1,
      },
    ],
    'page': <String, Object?>{'limit': pageLimit, 'cursor': null},
  };
  if (includeSessionId) payload['sessionId'] = 'caller-session';
  return ContractPayload(
    schemaVersion: 1,
    fields: <String, Object?>{
      'protocolVersion': 1,
      'requestId': context.requestId,
      'operation': 'execute',
      'generation': <String, Object?>{
        'projectId': 'fixture-project',
        'profileId': 'fixture-profile',
        'incarnationId': '0123456789abcdef0123456789abcdef',
        'profileRevision': 1,
        'sourceId': _sourceId(),
      },
      'payload': payload,
    },
  );
}

Map<String, Object?> _executeResponse({
  String? columnId,
  int rowCount = 1,
  bool partial = false,
  String? continuation,
  List<String> warnings = const <String>[],
}) => <String, Object?>{
  'schemaVersion': 2,
  'columns': <Object?>[
    <String, Object?>{
      'id': columnId ?? _columnId(),
      'name': 'Amount',
      'logicalType': 'integer',
      'nullable': false,
    },
  ],
  'rows': List<Object?>.generate(
    rowCount,
    (index) => <Object?>[
      <String, Object?>{'kind': 'integer', 'value': '${42 + index}'},
    ],
  ),
  'continuation': continuation,
  'partial': partial,
  'warnings': warnings,
};

final class _FixtureSetup {
  _FixtureSetup(
    ConnectionProfile profile,
    this.host, {
    TlsCertificateConsentPort? tlsCertificateConsent,
    ResolveProviderExecuteFrame? resolveExecuteFrame,
  }) {
    profiles = _FixtureProfiles(profile);
    generationGuard = SqlServerProfileGenerationGuard(profiles);
    sessions = SqlServerSessionRegistry(generationGuard: generationGuard);
    client = SqlServerConnectionClient(
      generationGuard: generationGuard,
      sessions: sessions,
      hostFactory: host,
      tlsCertificateConsent: tlsCertificateConsent,
      resolveExecuteFrame: resolveExecuteFrame,
    );
  }
  final _FixtureHostFactory host;
  late final _FixtureProfiles profiles;
  late final SqlServerProfileGenerationGuard generationGuard;
  late final SqlServerSessionRegistry sessions;
  late final SqlServerConnectionClient client;
}

final class _FixtureTlsCertificateConsent implements TlsCertificateConsentPort {
  _FixtureTlsCertificateConsent(this.profile);
  final ConnectionProfile profile;

  @override
  Future<EngineResult<TlsCertificatePin>> consumeApprovedPin(
    ConnectionProfile requested,
    OperationContext context,
  ) async {
    if (requested.id != profile.id || requested.revision != profile.revision) {
      return const EngineResult<TlsCertificatePin>.failure(
        EngineFailure(
          code: 'tls_consent_scope_mismatch',
          message: 'Certificate consent is unavailable.',
        ),
      );
    }
    final approvedAt = DateTime.now().toUtc();
    return EngineResult<TlsCertificatePin>.success(
      TlsCertificatePin(
        consentId: 'fixture-consent',
        generation: SourceGenerationStamp(
          projectId: profile.projectId,
          profileId: profile.id,
          incarnationId: profile.incarnationId,
          profileRevision: profile.revision,
          sourceId:
              'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}',
        ),
        principalId: 'fixture-user',
        host: profile.endpoint.host,
        port: profile.endpoint.port,
        sha256: List<String>.filled(64, '0').join(),
        certificateDer: const [0x30, 0x00],
        approvedAt: approvedAt,
        expiresAt: approvedAt.add(const Duration(minutes: 1)),
      ),
    );
  }
}

final class _FixtureProfiles implements ConnectionProfilePort {
  _FixtureProfiles(this.current);
  ConnectionProfile current;
  @override
  Future<ConnectionProfile?> getById(
    String id,
    OperationContext context,
  ) async => id == current.id ? current : null;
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
  Future<List<ConnectionProfile>> list(OperationContext context) async => [
    current,
  ];
  @override
  Future<void> delete(
    String id,
    String expectedIncarnationId,
    int expectedRevision,
    OperationContext context,
  ) => throw UnimplementedError();
}

final class _FixtureHostFactory implements ProviderHostProcessFactory {
  _FixtureHostFactory({
    this.rejectCredentials = false,
    this.noConnectResponse = false,
    this.noResponseOperation,
    this.executeResponse,
  }) : channel = _FixtureHostChannel(
         rejectCredentials: rejectCredentials,
         noConnectResponse: noConnectResponse,
         noResponseOperation: noResponseOperation,
         executeResponse: executeResponse,
       );
  final bool rejectCredentials;
  final bool noConnectResponse;
  final String? noResponseOperation;
  final Map<String, Object?>? executeResponse;
  final _FixtureHostChannel channel;
  int starts = 0;
  @override
  Future<ProviderHostChannel> start() async {
    starts++;
    return channel;
  }
}

final class _FixtureHostChannel implements ProviderHostChannel {
  _FixtureHostChannel({
    required this.rejectCredentials,
    required this.noConnectResponse,
    required this.noResponseOperation,
    required this.executeResponse,
  }) {
    stdin = IOSink(_input.sink);
    _input.stream.listen((bytes) {
      if (_exit.isCompleted) return;
      for (final request in _decoder.add(bytes)) {
        requests.add(request);
        if (request['operation'] == 'connect' && !connectSeen.isCompleted)
          connectSeen.complete();
        if (request['operation'] == noResponseOperation &&
            !operationSeen.isCompleted) {
          operationSeen.complete();
        }
        final operation = request['operation'];
        final id = request['requestId']! as String;
        final Object? payload = switch (operation) {
          'hello' => {'protocolVersion': 1, 'host': 'sql_server'},
          'connect' when rejectCredentials => null,
          'connect' => {
            'sessionId': 'fixture-host-session',
            'identityScope': {
              'kind': 'sql_server_login',
              'principal': 'fixture-user',
            },
          },
          'execute' => executeResponse ?? <String, Object?>{},
          _ => <String, Object?>{},
        };
        final failed = operation == 'connect' && rejectCredentials;
        if ((operation == 'connect' && noConnectResponse ||
                operation == noResponseOperation) &&
            !failed)
          continue;
        _output.add(
          HostFrameCodec.encode({
            'protocolVersion': 1,
            'requestId': id,
            'ok': !failed,
            if (failed)
              'error': {'code': 'authentication_denied', 'retryable': false},
            if (!failed) 'payload': payload,
          }),
        );
      }
    });
  }
  final bool rejectCredentials;
  final bool noConnectResponse;
  final String? noResponseOperation;
  final Map<String, Object?>? executeResponse;
  final Completer<void> connectSeen = Completer<void>();
  final Completer<void> operationSeen = Completer<void>();
  bool killed = false;
  final StreamController<List<int>> _output = StreamController<List<int>>();
  final StreamController<List<int>> _errors = StreamController<List<int>>();
  // The IOSink owns this controller and closes it when the fixture exits.
  // ignore: close_sinks
  final StreamController<List<int>> _input = StreamController<List<int>>();
  final HostFrameDecoder _decoder = HostFrameDecoder();
  final List<Map<String, Object?>> requests = [];
  late final IOSink stdin;
  final Completer<int> _exit = Completer<int>();
  @override
  Stream<List<int>> get stdout => _output.stream;
  @override
  Stream<List<int>> get stderr => _errors.stream;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!_exit.isCompleted) {
      _exit.complete(-1);
      unawaited(stdin.close());
      unawaited(_output.close());
      unawaited(_errors.close());
    }
    return true;
  }
}
