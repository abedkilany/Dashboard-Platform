import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../transport/framed_host_transport.dart';
import 'sql_server_profile_generation_guard.dart';
import 'sql_server_authenticated_identity.dart';
import 'sql_server_session_registry.dart';
import '../transport/sql_server_execute_transport.dart';

const String sqlServerProviderId = 'sql_server';
const String sqlPasswordAuthMode = 'sqlPassword';
const String windowsIntegratedAuthMode = 'windowsIntegrated';

/// Opens a profile-scoped SQL Server provider session using a fixed host process.
final class SqlServerConnectionClient {
  SqlServerConnectionClient({
    required SqlServerProfileGenerationGuard generationGuard,
    required SqlServerSessionRegistry sessions,
    required ProviderHostProcessFactory hostFactory,
    TlsCertificateConsentPort? tlsCertificateConsent,
    ResolveProviderExecuteFrame? resolveExecuteFrame,
    Random? random,
  }) : _generationGuard = generationGuard,
       _sessions = sessions,
       _hostFactory = hostFactory,
       _tlsCertificateConsent = tlsCertificateConsent,
       _random = random ?? Random.secure() {
    _executeTransport = SqlServerExecuteTransport(
      sessions: sessions,
      resolver: resolveExecuteFrame,
    );
  }

  final SqlServerProfileGenerationGuard _generationGuard;
  final SqlServerSessionRegistry _sessions;
  final ProviderHostProcessFactory _hostFactory;
  final TlsCertificateConsentPort? _tlsCertificateConsent;
  late final SqlServerExecuteTransport _executeTransport;
  final Random _random;

  /// Executes one bounded page from the current D03 registered plan.
  Stream<EngineResult<QueryBatch>> execute(
    SessionRef session,
    AuthorizedPlan plan,
    OperationContext context, {
    PageRequest page = const PageRequest(limit: 100),
  }) => _executeTransport.execute(session, plan, context, page: page);

  Future<EngineResult<SessionRef>> connect(
    ConnectionProfile profile,
    SecretMaterial? secret,
    OperationContext context, {
    bool requestCertificatePin = false,
  }) async {
    FramedHostTransport? transport;
    List<int>? secretBytes;
    Map<String, Object?>? generation;
    Map<String, Object?>? connectPayload;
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
      Map<String, Object?>? certificatePin;
      if (requestCertificatePin) {
        final consent = _tlsCertificateConsent;
        if (consent == null) {
          return _failure('tls_consent_unavailable',
              'Certificate exceptions are not enabled for this build.');
        }
        final approved = await consent.consumeApprovedPin(profile, context);
        if (approved is! EngineSuccess<TlsCertificatePin>) {
          return _failure('tls_consent_unavailable',
              'Certificate exceptions are not enabled for this connection.');
        }
        final pin = approved.value;
        final now = DateTime.now().toUtc();
        final expectedGeneration = _generationGuard.capture(
          profile,
          sourceId: _sourceId(profile),
        );
        // Integrated identities cannot be independently bound before opening
        // the connection. Keep those exceptions fail-closed until an approved
        // identity/audit adapter can bind the actual Windows principal.
        if (authMode != sqlPasswordAuthMode ||
            pin.generation != expectedGeneration ||
            pin.host.toLowerCase() != profile.endpoint.host.toLowerCase() ||
            pin.port != profile.endpoint.port ||
            pin.principalId != username ||
            pin.certificateDer.isEmpty ||
            pin.certificateDer.length > 16 * 1024 ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(pin.sha256) ||
            pin.approvedAt.toUtc().isAfter(now) ||
            !pin.expiresAt.toUtc().isAfter(now) ||
            pin.expiresAt.difference(pin.approvedAt) >
                const Duration(minutes: 5)) {
          return _failure('tls_consent_unavailable',
              'Certificate exceptions are not enabled for this connection.');
        }
        certificatePin = <String, Object?>{
          'consentId': pin.consentId,
          'sha256': pin.sha256,
          'certificateDerBase64': base64Encode(pin.certificateDer),
          'expiresAt': pin.expiresAt.toUtc().toIso8601String(),
        };
      }

      transport = await FramedHostTransport.start(_hostFactory, context);
      if (!await _generationGuard.isCurrent(profile, context)) return _stale();
      final sourceId = _sourceId(profile);
      generation = _generationGuard
          .capture(profile, sourceId: sourceId)
          .toSqlServerJson();
      connectPayload = <String, Object?>{
        'host': profile.endpoint.host,
        'port': profile.endpoint.port,
        'database': profile.database,
        'authMode': authMode,
        'username': authMode == sqlPasswordAuthMode ? username : null,
        'credentialBytesBase64': secretBytes == null ? null : base64Encode(secretBytes),
        'encrypt': true,
        'trustServerCertificate': false,
        'certificatePin': certificatePin,
      };
      final response = await transport.request(
        'connect', connectPayload, context, generation: generation);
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
        appPrincipalId: context.principalId,
        appRoleId: context.roleId,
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
      // Drop references to encoded secret and public certificate material as
      // soon as the one connect frame has been sent or failed.
      connectPayload?.remove('credentialBytesBase64');
      connectPayload?.remove('certificatePin');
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
