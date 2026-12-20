import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../connection/sql_server_tls_consent.dart';

/// Process-local, explicit operator approval capability. Only a trusted UI
/// adapter should hold this instance and call [approve] after explicit consent
/// to an independently inspected fingerprint (never TOFU). The authorizing
/// app principal and role are captured with each one-attempt approval.
final class OneAttemptSqlServerTlsConsentSource
    implements SqlServerTlsConsentDecisionPort {
  OneAttemptSqlServerTlsConsentSource({this.maximumPending = 128});

  final int maximumPending;
  final Map<(String, String, String, int), _PendingApproval> _approvals = {};

  /// Called only through the already-authorized UI capability. The operation
  /// context supplies the app principal and nullable role scope; this provider
  /// intentionally defines no role vocabulary of its own.
  bool approve(
    ConnectionProfile profile,
    SqlServerTlsExceptionConsent approval,
    OperationContext context,
  ) {
    try {
      context.checkActive();
    } on Object {
      return false;
    }
    final key = _scope(profile);
    final principal = context.principalId;
    final now = DateTime.now().toUtc();
    _approvals.removeWhere(
      (_, pending) => !pending.consent.pin.expiresAt.toUtc().isAfter(now),
    );
    if (maximumPending <= 0 ||
        key == null ||
        context.projectId != profile.projectId ||
        principal == null ||
        principal.trim().isEmpty ||
        principal.length > 256 ||
        !_validPin(profile, approval.pin, now))
      return false;
    if (_approvals.length >= maximumPending || _approvals.containsKey(key))
      return false;
    _approvals[key] = _PendingApproval(approval, principal, context.roleId);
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
    final pending = _approvals[key];
    final principal = context.principalId;
    if (pending == null ||
        context.projectId != profile.projectId ||
        principal == null ||
        principal != pending.authorizingPrincipal ||
        context.roleId != pending.authorizingRole)
      return null;
    final now = DateTime.now().toUtc();
    if (!_validPin(profile, pending.consent.pin, now)) {
      _approvals.remove(key);
      return null;
    }
    _approvals.remove(key);
    return pending.consent;
  }

  (String, String, String, int)? _scope(ConnectionProfile profile) {
    if (profile.providerId != 'sql_server' ||
        profile.projectId.isEmpty ||
        profile.id.isEmpty ||
        !isValidProfileIncarnationId(profile.incarnationId) ||
        profile.revision <= 0)
      return null;
    return (
      profile.projectId,
      profile.id,
      profile.incarnationId,
      profile.revision,
    );
  }

  bool _validPin(
    ConnectionProfile profile,
    TlsCertificatePin pin,
    DateTime now,
  ) {
    final username = profile.parameters['username'];
    final expected = SourceGenerationStamp(
      projectId: profile.projectId,
      profileId: profile.id,
      incarnationId: profile.incarnationId,
      profileRevision: profile.revision,
      sourceId:
          'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}',
    );
    final approved = pin.approvedAt.toUtc();
    final expires = pin.expiresAt.toUtc();
    return username is TextParameterValue &&
        pin.generation == expected &&
        pin.host.toLowerCase() == profile.endpoint.host.toLowerCase() &&
        pin.port == profile.endpoint.port &&
        pin.principalId == username.value.trim() &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(pin.sha256) &&
        pin.certificateDer.isNotEmpty &&
        pin.certificateDer.length <= 16 * 1024 &&
        !approved.isAfter(now) &&
        expires.isAfter(now) &&
        expires.difference(approved) <= const Duration(minutes: 5);
  }
}

final class _PendingApproval {
  const _PendingApproval(
    this.consent,
    this.authorizingPrincipal,
    this.authorizingRole,
  );
  final SqlServerTlsExceptionConsent consent;
  final String authorizingPrincipal;
  final String? authorizingRole;
}

/// Durable redacted audit sink. [privateDirectory] must be supplied by trusted
/// platform bootstrap as an app-private directory with user-only access.
/// Failure to create, lock, write or flush the append log returns false. A
/// static per-path queue serializes all sink instances in one Dart isolate;
/// bootstrap must provide one writer isolate/process per directory. POSIX
/// advisory locks are not treated as cross-isolate/process serialization.
final class FileSqlServerTlsConsentAuditSink
    implements SqlServerTlsConsentAuditPort {
  FileSqlServerTlsConsentAuditSink({required this.privateDirectory});

  final Directory privateDirectory;
  static final Map<String, Future<void>> _isolateWriteTails = {};

  @override
  Future<bool> recordUse(
    SqlServerTlsConsentAuditEvent event,
    OperationContext context,
  ) {
    final key = privateDirectory.absolute.path;
    final previous = _isolateWriteTails[key] ?? Future<void>.value();
    final done = Completer<void>();
    _isolateWriteTails[key] = done.future;
    return previous.then((_) => _recordUseLocked(event, context)).whenComplete(
      () {
        done.complete();
        if (identical(_isolateWriteTails[key], done.future)) {
          _isolateWriteTails.remove(key);
        }
      },
    );
  }

  Future<bool> _recordUseLocked(
    SqlServerTlsConsentAuditEvent event,
    OperationContext context,
  ) async {
    RandomAccessFile? lock;
    try {
      context.checkActive();
      await privateDirectory.create(recursive: true);
      final lockFile = File(
        '${privateDirectory.path}${Platform.pathSeparator}tls-consent.lock',
      );
      lock = await lockFile.open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive);
      context.checkActive();
      final file = File(
        '${privateDirectory.path}${Platform.pathSeparator}tls-consent-audit.jsonl',
      );
      final auditFile = await file.open(mode: FileMode.append);
      try {
        await auditFile.writeString('${jsonEncode(_record(event, context))}\n');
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
        } on Object {
          // Always close the descriptor even if unlock reports an error.
        } finally {
          try {
            await lock.close();
          } on Object {
            /* fail closed */
          }
        }
      }
    }
  }

  Map<String, Object> _record(
    SqlServerTlsConsentAuditEvent event,
    OperationContext context,
  ) => {
    'schema': 1,
    'consentId': event.consentId,
    // Authentication supplies an opaque stable subject ID, never a display name.
    if (context.principalId case final principal?)
      'consumingSubject': principal,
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
