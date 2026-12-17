import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../transport/framed_host_transport.dart';
import 'sql_server_profile_generation_guard.dart';
import 'sql_server_authenticated_identity.dart';
import 'sql_server_session_registry.dart';
import 'sql_server_tls_consent.dart';

const String sqlServerProviderId = 'sql_server';
const String sqlPasswordAuthMode = 'sqlPassword';
const String windowsIntegratedAuthMode = 'windowsIntegrated';

/// Opens a profile-scoped SQL Server provider session using a fixed host process.
final class SqlServerConnectionClient {
  SqlServerConnectionClient({
    required SqlServerProfileGenerationGuard generationGuard,
    required SqlServerSessionRegistry sessions,
    required ProviderHostProcessFactory hostFactory,
    Random? random,
  }) : _generationGuard = generationGuard,
       _sessions = sessions,
       _hostFactory = hostFactory,
       _random = random ?? Random.secure();

  final SqlServerProfileGenerationGuard _generationGuard;
  final SqlServerSessionRegistry _sessions;
  final ProviderHostProcessFactory _hostFactory;
  final Random _random;

  Future<EngineResult<SessionRef>> connect(
    ConnectionProfile profile,
    SecretMaterial? secret,
    OperationContext context, {
    SqlServerTlsExceptionConsent? tlsConsent,
  }) async {
    FramedHostTransport? transport;
    List<int>? secretBytes;
    Map<String, Object?>? generation;
    try {
      context.checkActive();
      _validateProfile(profile, context);
      if (!await _generationGuard.isCurrent(profile, context)) return _stale();
      final authMode = _requiredText(profile, 'authMode');
      final username = _optionalText(profile, 'username');
      if (authMode == sqlPasswordAuthMode) {
        if (profile.credential == null ||
            profile.credential!.providerId != profile.providerId ||
            profile.credential!.id.isEmpty) {
          return _failure('credential_reference_invalid',
              'Saved SQL Server credentials are unavailable.');
        }
        if (secret == null || username == null || username.isEmpty) {
          return _failure('credentials_required', 'Enter SQL Server credentials.');
        }
        secretBytes = secret.exposeForVault();
        if (secretBytes.isEmpty || secretBytes.length > 16 * 1024) {
          return _failure('credentials_invalid', 'Review the saved credentials.');
        }
      } else if (authMode == windowsIntegratedAuthMode) {
        if (!Platform.isWindows || secret != null) {
          return _failure('auth_mode_unsupported',
              'Windows integrated authentication is unavailable for this connection.');
        }
      } else {
        return _failure('auth_mode_unsupported', 'Select a supported authentication mode.');
      }
      if (tlsConsent != null) {
        return _failure('tls_consent_unavailable',
            'Certificate exceptions are not enabled for this build.');
      }

      transport = await FramedHostTransport.start(_hostFactory, context);
      if (!await _generationGuard.isCurrent(profile, context)) return _stale();
      final sourceId = _sourceId(profile);
      generation = _generationGuard
          .capture(profile, sourceId: sourceId)
          .toSqlServerJson();
      final payload = <String, Object?>{
        'host': profile.endpoint.host,
        'port': profile.endpoint.port,
        if (profile.database != null) 'database': profile.database,
        'authMode': authMode,
        if (authMode == sqlPasswordAuthMode) 'username': username,
        if (secretBytes != null) 'credentialBytesBase64': base64Encode(secretBytes),
        'encrypt': true,
        'trustServerCertificate': false,
      };
      final response = await transport.request(
        'connect', payload, context, generation: generation);
      if (!await _generationGuard.isCurrent(profile, context)) {
        await _closeHostSession(transport, response['sessionId'], context, generation);
        return _stale();
      }
      final hostSessionId = response['sessionId'];
      if (hostSessionId is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(hostSessionId)) {
        return _failure('provider_protocol_error',
            'The SQL Server provider returned an invalid response.');
      }
      final identity = _parseIdentity(response['identityScope']);
      if (identity == null) {
        await _closeHostSession(transport, hostSessionId, context, generation);
        return _failure('provider_protocol_error',
            'The SQL Server provider returned invalid identity evidence.');
      }
      final session = _sessions.register(
        profile: profile,
        hostSessionId: hostSessionId,
        identity: identity,
        transport: transport,
      );
      transport = null;
      if (!await _generationGuard.isCurrent(profile, context)) {
        await _sessions.close(session, context);
        return _stale();
      }
      return EngineResult<SessionRef>.success(session);
    } on OperationCancelled {
      await _bestEffortGenerationRead(profile, context);
      return _failure('operation_cancelled', 'Connection was cancelled.');
    } on OperationDeadlineExceeded {
      await _bestEffortGenerationRead(profile, context);
      return _failure('operation_timeout', 'The connection attempt timed out.');
    } on HostTransportException catch (error) {
      if (!await _bestEffortGenerationRead(profile, context)) return _stale();
      return _failure(error.code, 'SQL Server connection failed.');
    } on Object {
      if (!await _bestEffortGenerationRead(profile, context)) return _stale();
      return _failure('provider_unavailable', 'SQL Server connection failed.');
    } finally {
      if (secretBytes != null) secretBytes.fillRange(0, secretBytes.length, 0);
      if (transport != null) await transport.close();
    }
  }


  Future<bool> _bestEffortGenerationRead(
    ConnectionProfile profile,
    OperationContext context,
  ) async {
    try {
      return await _generationGuard.isCurrent(profile, context);
    } on Object {
      return false;
    }
  }

  void _validateProfile(ConnectionProfile profile, OperationContext context) {
    if (context.projectId == null ||
        context.projectId != profile.projectId ||
        profile.providerId != sqlServerProviderId ||
        profile.id.trim().isEmpty ||
        !isValidProfileIncarnationId(profile.incarnationId) ||
        profile.revision < 1 ||
        profile.endpoint.scheme != 'sqlserver' ||
        !profile.endpoint.hasAuthority ||
        profile.endpoint.userInfo.isNotEmpty ||
        profile.endpoint.query.isNotEmpty ||
        profile.endpoint.fragment.isNotEmpty ||
        profile.endpoint.host.isEmpty ||
        profile.endpoint.host.length > 253 ||
        profile.endpoint.host.contains(';') ||
        profile.endpoint.host.contains(',') ||
        profile.endpoint.host.contains('\\') ||
        profile.endpoint.port < 1 ||
        profile.endpoint.port > 65535 ||
        (profile.database != null &&
            (profile.database!.isEmpty || profile.database!.length > 128))) {
      throw const HostTransportException('profile_invalid');
    }
  }

  String _requiredText(ConnectionProfile profile, String key) {
    final value = profile.parameters[key];
    if (value is TextParameterValue && value.value.trim().isNotEmpty) {
      return value.value.trim();
    }
    throw const HostTransportException('profile_invalid');
  }

  String? _optionalText(ConnectionProfile profile, String key) {
    final value = profile.parameters[key];
    if (value == null) return null;
    if (value is TextParameterValue && value.value.length <= 256) return value.value;
    throw const HostTransportException('profile_invalid');
  }


  SqlServerAuthenticatedIdentity? _parseIdentity(Object? value) {
    if (value is! Map<String, Object?> || value['kind'] != 'sql_server_login') return null;
    final principal = value['principal'];
    if (principal != null && (principal is! String || principal.length > 256)) return null;
    return SqlServerAuthenticatedIdentity(
      kind: 'sql_server_login',
      principal: principal as String?,
    );
  }

  String _sourceId(ConnectionProfile profile) =>
      'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}';

  String _newRequestId() => '${DateTime.now().toUtc().microsecondsSinceEpoch}-${_random.nextInt(1 << 32)}';

  Future<void> _closeHostSession(
    FramedHostTransport transport,
    Object? sessionId,
    OperationContext context,
    Map<String, Object?>? generation,
  ) async {
    if (sessionId is! String) return;
    try {
      await transport.request(
        'close', {'sessionId': sessionId}, context,
        generation: generation, requestId: _newRequestId());
    } on Object {
      // The host process is closed by the caller even if protocol cleanup fails.
    }
  }

  EngineResult<SessionRef> _stale() => _failure(
    'source_generation_changed', 'Connection profile changed; reconnect again.');

  EngineResult<SessionRef> _failure(String code, String message) =>
      EngineResult<SessionRef>.failure(
        EngineFailure(code: code, message: message, retryable: true));
}
