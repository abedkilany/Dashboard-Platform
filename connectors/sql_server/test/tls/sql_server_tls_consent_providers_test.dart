import 'dart:convert';
import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/connection/sql_server_tls_consent.dart';
import '../../lib/src/tls/sql_server_tls_consent_providers.dart';

void main() {
  test('explicit approval is scoped and consumed once', () async {
    final profile = _profile();
    final source = OneAttemptSqlServerTlsConsentSource();
    final consent = SqlServerTlsExceptionConsent(
      pin: _pin(profile),
      reasonCode: 'operator_approved',
    );
    expect(source.approve(profile, consent), isTrue);
    expect(source.approve(profile, consent), isFalse);
    expect(await source.consumeApproved(profile, _context()), same(consent));
    expect(await source.consumeApproved(profile, _context()), isNull);
  });

  test('audit appends redacted event and excludes certificate bytes', () async {
    final temp = await Directory.systemTemp.createTemp('tls-audit-');
    try {
      final sink = FileSqlServerTlsConsentAuditSink(privateDirectory: temp);
      final event = SqlServerTlsConsentAuditEvent(
        consentId: 'consent-1', reasonCode: 'operator_approved',
        projectId: 'project', profileId: 'profile', incarnationId: '0123456789abcdef0123456789abcdef',
        profileRevision: 3, host: 'db.example', port: 1433,
        principalId: 'operator', sha256: List.filled(64, 'a').join(),
        approvedAt: DateTime.utc(2026), expiresAt: DateTime.utc(2026, 1, 1, 0, 1),
      );
      expect(await sink.recordUse(event, _context()), isTrue);
      final text = await File('${temp.path}${Platform.pathSeparator}tls-consent-audit.jsonl').readAsString();
      expect(jsonDecode(text) as Map<String, dynamic>, containsPair('consentId', 'consent-1'));
      expect(text, isNot(contains('certificateDer')));
    } finally {
      await temp.delete(recursive: true);
    }
  });
}

ConnectionProfile _profile() => ConnectionProfile(
  id: 'profile', incarnationId: '0123456789abcdef0123456789abcdef',
  projectId: 'project', name: 'SQL', providerId: 'sql_server',
  endpoint: Uri(scheme: 'sqlserver', host: 'db.example', port: 1433),
  credential: null, revision: 3,
  parameters: const {'authMode': TextParameterValue('sqlPassword'), 'username': TextParameterValue('operator')},
);

TlsCertificatePin _pin(ConnectionProfile profile) {
  final now = DateTime.now().toUtc();
  return TlsCertificatePin(
    consentId: 'consent-1',
    generation: SourceGenerationStamp(projectId: profile.projectId, profileId: profile.id,
      incarnationId: profile.incarnationId, profileRevision: profile.revision,
      sourceId: 'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}'),
    principalId: 'operator', host: 'db.example', port: 1433,
    sha256: List.filled(64, 'a').join(), certificateDer: const [0x30, 0x00],
    approvedAt: now, expiresAt: now.add(const Duration(minutes: 1)),
  );
}

OperationContext _context() => OperationContext(
  correlationId: 'tls-test', cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)), projectId: 'project',
);
