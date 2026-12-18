import 'package:dashboard_contracts/dashboard_contracts.dart';

const String _sqlServerProviderId = 'sql_server';
const String _sqlPasswordAuthMode = 'sqlPassword';
const int _maximumConsumedConsentIds = 4096;

/// One explicit, in-memory approval for an exact certificate and profile.
/// Implementations must obtain this from a trusted user-consent flow; a pin
/// learned only from the connection being evaluated is not independent consent.
final class SqlServerTlsExceptionConsent {
  const SqlServerTlsExceptionConsent({
    required this.pin,
    required this.reasonCode,
  });

  final TlsCertificatePin pin;

  /// Safe, stable reason code. Free-form text and secrets are never audited.
  final String reasonCode;
}

/// Trusted UI/host authority that consumes one approved decision at most once.
abstract interface class SqlServerTlsConsentDecisionPort {
  Future<SqlServerTlsExceptionConsent?> consumeApproved(
    ConnectionProfile profile,
    OperationContext context,
  );
}

/// Durable, privacy-reviewed audit sink. `true` means the event was recorded.
abstract interface class SqlServerTlsConsentAuditPort {
  Future<bool> recordUse(
    SqlServerTlsConsentAuditEvent event,
    OperationContext context,
  );
}

/// Redacted audit facts for one exact consent use. Certificate DER and secrets
/// are deliberately excluded.
final class SqlServerTlsConsentAuditEvent {
  const SqlServerTlsConsentAuditEvent({
    required this.consentId,
    required this.reasonCode,
    required this.projectId,
    required this.profileId,
    required this.incarnationId,
    required this.profileRevision,
    required this.host,
    required this.port,
    required this.principalId,
    required this.sha256,
    required this.approvedAt,
    required this.expiresAt,
  });

  final String consentId;
  final String reasonCode;
  final String projectId;
  final String profileId;
  final String incarnationId;
  final int profileRevision;
  final String host;
  final int port;
  final String principalId;
  final String sha256;
  final DateTime approvedAt;
  final DateTime expiresAt;
}

/// Bridges explicit consent to the connector's existing public consent port.
/// The host still verifies the presented DER against the approved fingerprint.
/// No certificate exception is returned unless the exact scoped approval was
/// consumed and its audit event succeeded first.
final class SqlServerTlsConsentAuthority implements TlsCertificateConsentPort {
  SqlServerTlsConsentAuthority({required this.decisions, required this.audit});

  final SqlServerTlsConsentDecisionPort decisions;
  final SqlServerTlsConsentAuditPort audit;
  final Set<String> _consumedConsentIds = <String>{};

  @override
  Future<EngineResult<TlsCertificatePin>> consumeApprovedPin(
    ConnectionProfile profile,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      if (!_validRequestedProfile(profile, context)) return _denied();

      final consent = await decisions.consumeApproved(profile, context);
      context.checkActive();
      if (consent == null || !_validConsent(consent, profile, context)) {
        return _denied();
      }

      final pin = consent.pin;
      if (_consumedConsentIds.length >= _maximumConsumedConsentIds ||
          !_consumedConsentIds.add(pin.consentId)) {
        return _denied();
      }

      final event = SqlServerTlsConsentAuditEvent(
        consentId: pin.consentId,
        reasonCode: consent.reasonCode,
        projectId: profile.projectId,
        profileId: profile.id,
        incarnationId: profile.incarnationId,
        profileRevision: profile.revision,
        host: profile.endpoint.host,
        port: profile.endpoint.port,
        principalId: pin.principalId,
        sha256: pin.sha256,
        approvedAt: pin.approvedAt.toUtc(),
        expiresAt: pin.expiresAt.toUtc(),
      );
      if (!await audit.recordUse(event, context)) return _denied();
      context.checkActive();
      if (!_validConsent(consent, profile, context)) return _denied();
      return EngineResult<TlsCertificatePin>.success(pin);
    } on Object {
      // Unknown consent/audit failures never enable a certificate exception.
      return _denied();
    }
  }

  bool _validRequestedProfile(
    ConnectionProfile profile,
    OperationContext context,
  ) {
    final username = profile.parameters['username'];
    final authMode = profile.parameters['authMode'];
    return context.projectId != null &&
        context.projectId == profile.projectId &&
        profile.providerId == _sqlServerProviderId &&
        profile.revision > 0 &&
        isValidProfileIncarnationId(profile.incarnationId) &&
        profile.endpoint.scheme == 'sqlserver' &&
        profile.endpoint.host.isNotEmpty &&
        profile.endpoint.port >= 1 &&
        profile.endpoint.port <= 65535 &&
        authMode is TextParameterValue &&
        authMode.value == _sqlPasswordAuthMode &&
        username is TextParameterValue &&
        username.value.trim().isNotEmpty &&
        username.value.length <= 256;
  }

  bool _validConsent(
    SqlServerTlsExceptionConsent consent,
    ConnectionProfile profile,
    OperationContext context,
  ) {
    final pin = consent.pin;
    final username = profile.parameters['username'];
    if (username is! TextParameterValue) return false;
    final expectedGeneration = SourceGenerationStamp(
      projectId: profile.projectId,
      profileId: profile.id,
      incarnationId: profile.incarnationId,
      profileRevision: profile.revision,
      sourceId:
          'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}',
    );
    final now = DateTime.now().toUtc();
    return _safeReasonCode.hasMatch(consent.reasonCode) &&
        pin.generation == expectedGeneration &&
        pin.principalId == username.value.trim() &&
        pin.host.toLowerCase() == profile.endpoint.host.toLowerCase() &&
        pin.port == profile.endpoint.port &&
        pin.approvedAt.toUtc().compareTo(now) <= 0 &&
        pin.expiresAt.toUtc().isAfter(now) &&
        pin.expiresAt.difference(pin.approvedAt) <=
            const Duration(minutes: 5) &&
        context.projectId == profile.projectId;
  }

  EngineResult<TlsCertificatePin> _denied() =>
      const EngineResult<TlsCertificatePin>.failure(
        EngineFailure(
          code: 'tls_consent_unavailable',
          message: 'Certificate exceptions are not enabled for this connection.',
        ),
      );

  static final RegExp _safeReasonCode = RegExp(r'^[a-z][a-z0-9_]{0,63}$');
}
