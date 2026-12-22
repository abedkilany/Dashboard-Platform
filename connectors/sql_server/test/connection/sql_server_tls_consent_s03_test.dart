import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/connection/sql_server_tls_consent.dart';

void main() {
  group('SQL Server TLS consent authority', () {
    test('returns an exactly scoped pin only after audit succeeds', () async {
      final profile = _profile();
      final pin = _pin(profile);
      final source = _DecisionSource(_consent(pin));
      final audit = _AuditSink();
      final authority = SqlServerTlsConsentAuthority(
        decisions: source,
        audit: audit,
      );

      final result = await authority.consumeApprovedPin(profile, _context());

      expect(result, isA<EngineSuccess<TlsCertificatePin>>());
      expect((result as EngineSuccess<TlsCertificatePin>).value, same(pin));
      expect(source.calls, 1);
      expect(audit.events, hasLength(1));
      expect(audit.events.single.sha256, pin.sha256);
      expect(audit.events.single.profileRevision, profile.revision);
      expect(audit.events.single.principalId, 'fixture-user');
    });

    test('fails closed when audit returns false or throws', () async {
      for (final audit in <_AuditSink>[
        _AuditSink(accepted: false),
        _AuditSink(throws: true),
      ]) {
        final profile = _profile();
        final authority = SqlServerTlsConsentAuthority(
          decisions: _DecisionSource(_consent(_pin(profile))),
          audit: audit,
        );

        final result = await authority.consumeApprovedPin(profile, _context());

        expect(result, isA<EngineFailed<TlsCertificatePin>>());
        expect(audit.events, hasLength(1));
      }
    });

    test('rejects expired and stale-generation pins before audit', () async {
      final profile = _profile();
      final expired = _pin(
        profile,
        approvedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 2)),
        expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      );
      final stale = _pin(profile, revision: profile.revision + 1);

      for (final consent in <SqlServerTlsExceptionConsent>[
        _consent(expired),
        _consent(stale),
      ]) {
        final audit = _AuditSink();
        final result = await SqlServerTlsConsentAuthority(
          decisions: _DecisionSource(consent),
          audit: audit,
        ).consumeApprovedPin(profile, _context());

        expect(result, isA<EngineFailed<TlsCertificatePin>>());
        expect(audit.events, isEmpty);
      }
    });

    test('rejects endpoint and principal mismatch before audit', () async {
      final profile = _profile();
      for (final pin in <TlsCertificatePin>[
        _pin(profile, host: 'other.example'),
        _pin(profile, principalId: 'other-user'),
      ]) {
        final audit = _AuditSink();
        final result = await SqlServerTlsConsentAuthority(
          decisions: _DecisionSource(_consent(pin)),
          audit: audit,
        ).consumeApprovedPin(profile, _context());

        expect(result, isA<EngineFailed<TlsCertificatePin>>());
        expect(audit.events, isEmpty);
      }
    });

    test(
      'consumes a consent identifier once even if source replays it',
      () async {
        final profile = _profile();
        final source = _DecisionSource(_consent(_pin(profile)));
        final audit = _AuditSink();
        final authority = SqlServerTlsConsentAuthority(
          decisions: source,
          audit: audit,
        );

        final first = await authority.consumeApprovedPin(profile, _context());
        final replay = await authority.consumeApprovedPin(profile, _context());

        expect(first, isA<EngineSuccess<TlsCertificatePin>>());
        expect(replay, isA<EngineFailed<TlsCertificatePin>>());
        expect(audit.events, hasLength(1));
      },
    );

    test('does not consume or audit when context is cancelled', () async {
      final profile = _profile();
      final source = _DecisionSource(_consent(_pin(profile)));
      final audit = _AuditSink();
      final cancellation = CancellationToken()..cancel();

      final result = await SqlServerTlsConsentAuthority(
        decisions: source,
        audit: audit,
      ).consumeApprovedPin(profile, _context(cancellation: cancellation));

      expect(result, isA<EngineFailed<TlsCertificatePin>>());
      expect(source.calls, 0);
      expect(audit.events, isEmpty);
    });

    test(
      'does not return a pin if cancellation arrives during the audit',
      () async {
        final profile = _profile();
        final cancellation = CancellationToken();
        final audit = _AuditSink(onRecord: cancellation.cancel);
        final result = await SqlServerTlsConsentAuthority(
          decisions: _DecisionSource(_consent(_pin(profile))),
          audit: audit,
        ).consumeApprovedPin(profile, _context(cancellation: cancellation));

        expect(result, isA<EngineFailed<TlsCertificatePin>>());
        expect(audit.events, hasLength(1));
      },
    );
  });
}

ConnectionProfile _profile() => ConnectionProfile(
  id: 'fixture-profile',
  incarnationId: '0123456789abcdef0123456789abcdef',
  projectId: 'fixture-project',
  name: 'Fixture SQL Server',
  providerId: 'sql_server',
  endpoint: Uri(scheme: 'sqlserver', host: 'db.example', port: 1433),
  credential: null,
  parameters: const <String, ConnectionParameterValue?>{
    'authMode': TextParameterValue('sqlPassword'),
    'username': TextParameterValue('fixture-user'),
  },
  revision: 3,
);

OperationContext _context({CancellationToken? cancellation}) =>
    OperationContext(
      correlationId: 'tls-consent-test',
      cancellation: cancellation ?? CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      projectId: 'fixture-project',
    );

TlsCertificatePin _pin(
  ConnectionProfile profile, {
  String? host,
  String? principalId,
  int? revision,
  DateTime? approvedAt,
  DateTime? expiresAt,
}) {
  final approved = approvedAt ?? DateTime.now().toUtc();
  return TlsCertificatePin(
    consentId: 'consent-1',
    generation: SourceGenerationStamp(
      projectId: profile.projectId,
      profileId: profile.id,
      incarnationId: profile.incarnationId,
      profileRevision: revision ?? profile.revision,
      sourceId:
          'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}',
    ),
    principalId: principalId ?? 'fixture-user',
    host: host ?? profile.endpoint.host,
    port: profile.endpoint.port,
    sha256: List<String>.filled(64, 'a').join(),
    certificateDer: const <int>[0x30, 0x00],
    approvedAt: approved,
    expiresAt: expiresAt ?? approved.add(const Duration(minutes: 1)),
  );
}

SqlServerTlsExceptionConsent _consent(TlsCertificatePin pin) =>
    SqlServerTlsExceptionConsent(pin: pin, reasonCode: 'operator_approved');

final class _DecisionSource implements SqlServerTlsConsentDecisionPort {
  _DecisionSource(this.consent);
  final SqlServerTlsExceptionConsent consent;
  int calls = 0;

  @override
  Future<SqlServerTlsExceptionConsent?> consumeApproved(
    ConnectionProfile profile,
    OperationContext context,
  ) async {
    calls++;
    return consent;
  }
}

final class _AuditSink implements SqlServerTlsConsentAuditPort {
  _AuditSink({this.accepted = true, this.throws = false, this.onRecord});
  final bool accepted;
  final bool throws;
  final void Function()? onRecord;
  final List<SqlServerTlsConsentAuditEvent> events =
      <SqlServerTlsConsentAuditEvent>[];

  @override
  Future<bool> recordUse(
    SqlServerTlsConsentAuditEvent event,
    OperationContext context,
  ) async {
    events.add(event);
    onRecord?.call();
    if (throws) throw StateError('fixture audit unavailable');
    return accepted;
  }
}
