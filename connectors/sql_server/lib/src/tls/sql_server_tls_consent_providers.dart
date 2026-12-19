import 'dart:convert';
import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../connection/sql_server_tls_consent.dart';

/// Process-local, explicit operator approval capability. Only a trusted UI
/// adapter may call [approve]; it must have obtained the DER fingerprint from
/// an independent certificate inspection/verification flow (never TOFU).
/// Approvals are exact-profile, short-lived and can be consumed once.
final class OneAttemptSqlServerTlsConsentSource
    implements SqlServerTlsConsentDecisionPort {
  OneAttemptSqlServerTlsConsentSource();

  final Map<String, SqlServerTlsExceptionConsent> _approvals = {};

  /// Installs one approval after explicit user consent. Replacing an existing
  /// approval is rejected to avoid silently changing the approved identity.
  bool approve(ConnectionProfile profile, SqlServerTlsExceptionConsent approval) {
    final key = _scope(profile);
    if (key == null || _approvals.containsKey(key)) return false;
    _approvals[key] = approval;
    return true;
  }

  @override
  Future<SqlServerTlsExceptionConsent?> consumeApproved(
    ConnectionProfile profile,
    OperationContext context,
  ) async {
    context.checkActive();
    final key = _scope(profile);
    if (key == null) return null;
    final approval = _approvals.remove(key);
    context.checkActive();
    return approval;
  }

  String? _scope(ConnectionProfile profile) {
    if (profile.providerId != 'sql_server' ||
        !isValidProfileIncarnationId(profile.incarnationId) ||
        profile.revision <= 0) return null;
    return '${profile.projectId}\u0000${profile.id}\u0000${profile.incarnationId}\u0000${profile.revision}';
  }
}

/// Durable redacted audit sink. [privateDirectory] must be supplied by trusted
/// platform bootstrap as an app-private directory with user-only access.
/// Failure to create, lock, write or flush the append log returns false.
final class FileSqlServerTlsConsentAuditSink
    implements SqlServerTlsConsentAuditPort {
  FileSqlServerTlsConsentAuditSink({required this.privateDirectory});

  final Directory privateDirectory;

  @override
  Future<bool> recordUse(
    SqlServerTlsConsentAuditEvent event,
    OperationContext context,
  ) async {
    RandomAccessFile? lock;
    try {
      context.checkActive();
      await privateDirectory.create(recursive: true);
      final lockFile = File('${privateDirectory.path}${Platform.pathSeparator}tls-consent.lock');
      lock = await lockFile.open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive);
      context.checkActive();
      final file = File('${privateDirectory.path}${Platform.pathSeparator}tls-consent-audit.jsonl');
      final auditFile = await file.open(mode: FileMode.append);
      try {
        await auditFile.writeString('${jsonEncode(_record(event))}\n');
        await auditFile.flush();
      } finally {
        await auditFile.close();
      }
      context.checkActive();
      return true;
    } on Object {
      return false;
    } finally {
      if (lock != null) {
        try {
          await lock.unlock();
          await lock.close();
        } on Object {
          // A failed unlock/close cannot retroactively enable consent.
        }
      }
    }
  }

  Map<String, Object> _record(SqlServerTlsConsentAuditEvent event) => {
    'schema': 1,
    'consentId': event.consentId,
    'reasonCode': event.reasonCode,
    'projectId': event.projectId,
    'profileId': event.profileId,
    'incarnationId': event.incarnationId,
    'profileRevision': event.profileRevision,
    'host': event.host,
    'port': event.port,
    'principalId': event.principalId,
    'sha256': event.sha256,
    'approvedAt': event.approvedAt.toUtc().toIso8601String(),
    'expiresAt': event.expiresAt.toUtc().toIso8601String(),
  };
}
