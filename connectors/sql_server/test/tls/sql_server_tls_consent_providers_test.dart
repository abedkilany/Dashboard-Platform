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
    expect(source.approve(profile, consent, _context()), isTrue);
    expect(source.approve(profile, consent, _context()), isFalse);
    expect(await source.consumeApproved(profile, _context()), same(consent));
    expect(await source.consumeApproved(profile, _context()), isNull);
  });

  test('rejects stale, mismatched, and over-cap approvals', () {
    final profile = _profile();
    final source = OneAttemptSqlServerTlsConsentSource(maximumPending: 1);
    final now = DateTime.now().toUtc();
    final expired = _pin(profile, approvedAt: now.subtract(const Duration(minutes: 2)), expiresAt: now.subtract(const Duration(minutes: 1)));
    expect(source.approve(profile, SqlServerTlsExceptionConsent(pin: expired, reasonCode: 'operator_approved'), _context()), isFalse);
    final wrongScope = _pin(profile, host: 'other.example');
    expect(source.approve(profile, SqlServerTlsExceptionConsent(pin: wrongScope, reasonCode: 'operator_approved'), _context()), isFalse);
    expect(source.approve(profile, SqlServerTlsExceptionConsent(pin: _pin(profile), reasonCode: 'operator_approved'), _context()), isTrue);
    expect(source.approve(_profile(id: 'second'), SqlServerTlsExceptionConsent(pin: _pin(_profile(id: 'second')), reasonCode: 'operator_approved'), _context()), isFalse);
  });

  test('different principal or nullable role cannot burn approval', () async {
    final profile = _profile();
    final source = OneAttemptSqlServerTlsConsentSource();
    final consent = SqlServerTlsExceptionConsent(pin: _pin(profile), reasonCode: 'operator_approved');
    expect(source.approve(profile, consent, _context(roleId: null)), isTrue);
    expect(await source.consumeApproved(profile, _context(principalId: 'bob', roleId: null)), isNull);
    expect(await source.consumeApproved(profile, _context(roleId: 'other')), isNull);
    expect(await source.consumeApproved(profile, _context(principalId: null, roleId: null)), isNull);
    expect(await source.consumeApproved(profile, _context(projectId: 'other', roleId: null)), isNull);
    await expectLater(source.consumeApproved(profile, _context(cancellation: CancellationToken()..cancel())), throwsA(anything));
    expect(await source.consumeApproved(profile, _context(roleId: null)), same(consent));
  });

  test('approval that expires before consumption is discarded', () async {
    final profile = _profile();
    final source = OneAttemptSqlServerTlsConsentSource();
    final now = DateTime.now().toUtc();
    final pin = _pin(profile, expiresAt: now.add(const Duration(milliseconds: 100)));
    expect(source.approve(profile, SqlServerTlsExceptionConsent(pin: pin, reasonCode: 'operator_approved'), _context(roleId: 'custom_admin')), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(await source.consumeApproved(profile, _context(roleId: 'custom_admin')), isNull);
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
      expect(jsonDecode(text) as Map<String, dynamic>, containsPair('consumingSubject', 'alice'));
      expect(text, isNot(contains('certificateDer')));
    } finally {
      await temp.delete(recursive: true);
    }
  });

  test('concurrent calls append complete lines and denied IO fails closed', () async {
    final temp = await Directory.systemTemp.createTemp('tls-audit-race-');
    try {
      final sink = FileSqlServerTlsConsentAuditSink(privateDirectory: temp);
      final results = await Future.wait(List.generate(20, (i) => sink.recordUse(_event('consent-$i'), _context())));
      expect(results, everyElement(isTrue));
      final lines = await File('${temp.path}${Platform.pathSeparator}tls-consent-audit.jsonl').readAsLines();
      expect(lines, hasLength(20));
      expect(lines.map((line) => jsonDecode(line)), hasLength(20));
      final deniedPath = File('${temp.path}${Platform.pathSeparator}not-a-directory');
      await deniedPath.writeAsString('occupied');
      expect(await FileSqlServerTlsConsentAuditSink(privateDirectory: Directory(deniedPath.path)).recordUse(_event('denied'), _context()), isFalse);
    } finally {
      await temp.delete(recursive: true);
    }
  });
}

SqlServerTlsConsentAuditEvent _event(String id) => SqlServerTlsConsentAuditEvent(
  consentId: id, reasonCode: 'operator_approved', projectId: 'project', profileId: 'profile',
  incarnationId: '0123456789abcdef0123456789abcdef', profileRevision: 3,
  host: 'db.example', port: 1433, principalId: 'operator', sha256: List.filled(64, 'a').join(),
  approvedAt: DateTime.utc(2026), expiresAt: DateTime.utc(2026, 1, 1, 0, 1),
);

ConnectionProfile _profile({String id = 'profile'}) => ConnectionProfile(
  id: id, incarnationId: '0123456789abcdef0123456789abcdef',
  projectId: 'project', name: 'SQL', providerId: 'sql_server',
  endpoint: Uri(scheme: 'sqlserver', host: 'db.example', port: 1433),
  credential: null, revision: 3,
  parameters: const {'authMode': TextParameterValue('sqlPassword'), 'username': TextParameterValue('operator')},
);

TlsCertificatePin _pin(ConnectionProfile profile, {String? host, DateTime? approvedAt, DateTime? expiresAt}) {
  final now = DateTime.now().toUtc();
  return TlsCertificatePin(
    consentId: 'consent-1',
    generation: SourceGenerationStamp(projectId: profile.projectId, profileId: profile.id,
      incarnationId: profile.incarnationId, profileRevision: profile.revision,
      sourceId: 'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}'),
    principalId: 'operator', host: host ?? 'db.example', port: 1433,
    sha256: List.filled(64, 'a').join(), certificateDer: const [0x30, 0x00],
    approvedAt: approvedAt ?? now, expiresAt: expiresAt ?? now.add(const Duration(minutes: 1)),
  );
}

OperationContext _context({String? principalId = 'alice', String? roleId = 'operator', String? projectId = 'project', CancellationToken? cancellation}) => OperationContext(
  correlationId: 'tls-test', cancellation: cancellation ?? CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)), projectId: projectId,
  principalId: principalId, roleId: roleId,
);
