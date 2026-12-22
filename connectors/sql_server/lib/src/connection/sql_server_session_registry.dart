import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../transport/framed_host_transport.dart';
import 'sql_server_authenticated_identity.dart';
import 'sql_server_profile_generation_guard.dart';

/// Binds opaque sessions to a captured profile generation and one private host.
final class SqlServerSessionRegistry {
  SqlServerSessionRegistry({
    required SqlServerProfileGenerationGuard generationGuard,
    Random? random,
  }) : _generationGuard = generationGuard,
       _random = random ?? Random.secure();

  final SqlServerProfileGenerationGuard _generationGuard;
  final Random _random;
  final Map<String, SqlServerSessionBinding> _sessions = {};

  SessionRef register({
    required ConnectionProfile profile,
    required String hostSessionId,
    required SqlServerAuthenticatedIdentity identity,
    required String? appPrincipalId,
    required String? appRoleId,
    required FramedHostTransport transport,
  }) {
    if (profile.projectId.isEmpty ||
        profile.id.isEmpty ||
        !isValidProfileIncarnationId(profile.incarnationId) ||
        profile.revision < 1 ||
        identity.kind.isEmpty ||
        (identity.principal?.isEmpty ?? false) ||
        appPrincipalId == null ||
        appPrincipalId.isEmpty) {
      throw ArgumentError('Invalid SQL Server session binding.');
    }
    final sourceId =
        'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}';
    final ref = SessionRef(_newSessionId());
    _sessions[ref.value] = SqlServerSessionBinding(
      session: ref,
      hostSessionId: hostSessionId,
      identity: identity,
      appPrincipalId: appPrincipalId,
      appRoleId: appRoleId,
      profile: profile,
      stamp: _generationGuard.capture(profile, sourceId: sourceId),
      transport: transport,
    );
    return ref;
  }

  Future<Map<String, Object?>> request(
    SessionRef session,
    String operation,
    Map<String, Object?> payload,
    OperationContext context, {
    String? requestId,
  }) async {
    if (!const {
          'listDatabases',
          'schema',
          'grants',
          'execute',
          'cancel',
        }.contains(operation) ||
        _containsRawSqlKey(payload)) {
      throw const HostTransportException('operation_unsupported');
    }
    final binding = _sessions[session.value];
    if (binding == null)
      throw const HostTransportException('source_generation_changed');
    _validateCaller(binding, context);
    await _requireCurrent(binding, context);
    // Every session-bound wire ID is connector-owned.  The in-process binder
    // sends the R1 payload without sessionId; even a matching caller value is
    // rejected so it can never become the source of the native identity.
    if (payload.containsKey('sessionId')) {
      throw const HostTransportException('source_generation_changed');
    }
    late final Map<String, Object?> result;
    try {
      result = await binding.transport.request(
        operation,
        <String, Object?>{...payload, 'sessionId': binding.hostSessionId},
        context,
        generation: binding.stamp.toSqlServerJson(),
        requestId: requestId,
      );
    } on HostTransportException catch (error) {
      if (_invalidatesSession(error.code)) await _discard(session.value);
      rethrow;
    }
    await _requireCurrent(binding, context);
    _validateCaller(binding, context);
    return result;
  }

  Future<SqlServerAuthenticatedIdentity?> identityForSession(
    SessionRef session,
    OperationContext context,
  ) async {
    final binding = _sessions[session.value];
    if (binding == null) return null;
    try {
      _validateCaller(binding, context);
      if (!identical(_sessions[session.value], binding)) return null;
      if (await _generationGuard.isCurrent(binding.profile, context) &&
          identical(_sessions[session.value], binding)) {
        return binding.identity;
      }
      await _discard(session.value);
      return null;
    } on Object {
      return null;
    }
  }

  Future<SourceGenerationStamp?> generationForSession(
    SessionRef session,
    OperationContext context,
  ) async {
    final binding = _sessions[session.value];
    if (binding == null) return null;
    try {
      _validateCaller(binding, context);
      if (!identical(_sessions[session.value], binding)) return null;
      if (await _generationGuard.isCurrent(binding.profile, context) &&
          identical(_sessions[session.value], binding))
        return binding.stamp;
      await _discard(session.value);
      return null;
    } on Object {
      return null;
    }
  }

  Future<EngineResult<void>> close(
    SessionRef session,
    OperationContext context,
  ) async {
    final binding = _sessions[session.value];
    if (binding == null) return const EngineResult<void>.success(null);
    try {
      _validateCaller(binding, context);
    } on HostTransportException {
      return const EngineResult<void>.failure(
        EngineFailure(
          code: 'source_generation_changed',
          message: 'SQL Server session is unavailable.',
        ),
      );
    }
    _sessions.remove(session.value);
    try {
      await binding.transport.request(
        'close',
        <String, Object?>{'sessionId': binding.hostSessionId},
        context,
        generation: binding.stamp.toSqlServerJson(),
      );
      await binding.transport.close();
      return const EngineResult<void>.success(null);
    } on Object {
      await binding.transport.close();
      return const EngineResult<void>.failure(
        EngineFailure(
          code: 'provider_close_failed',
          message: 'SQL Server session could not be closed.',
          retryable: true,
        ),
      );
    }
  }

  Future<void> discard(String sessionId) => _discard(sessionId);

  /// Closes the exact session invalidated by a permission transition. The
  /// caller scope is checked before removing its binding.
  Future<bool> invalidateSession(
    SessionRef session,
    OperationContext context,
  ) async {
    final binding = _sessions[session.value];
    if (binding == null) return true;
    _validateCaller(binding, context);
    if (!identical(_sessions[session.value], binding)) return false;
    await _discard(session.value);
    return true;
  }

  Future<void> _requireCurrent(
    SqlServerSessionBinding binding,
    OperationContext context,
  ) async {
    try {
      if (!identical(_sessions[binding.session.value], binding)) {
        throw const HostTransportException('source_generation_changed');
      }
      if (!await _generationGuard.isCurrent(binding.profile, context)) {
        await _discard(binding.session.value);
        throw const HostTransportException('source_generation_changed');
      }
      if (!identical(_sessions[binding.session.value], binding)) {
        throw const HostTransportException('source_generation_changed');
      }
    } on HostTransportException {
      rethrow;
    } on OperationCancelled {
      await _discard(binding.session.value);
      rethrow;
    } on OperationDeadlineExceeded {
      await _discard(binding.session.value);
      rethrow;
    } on Object {
      await _discard(binding.session.value);
      throw const HostTransportException('source_generation_unknown');
    }
  }

  void _validateCaller(
    SqlServerSessionBinding binding,
    OperationContext context,
  ) {
    if (context.projectId != binding.profile.projectId ||
        context.principalId == null ||
        context.principalId != binding.appPrincipalId ||
        context.roleId != binding.appRoleId) {
      throw const HostTransportException('source_generation_changed');
    }
  }

  bool _invalidatesSession(String code) => const {
    'source_generation_changed',
    'session_unknown',
    'host_closed',
    'host_io_error',
    'protocol_mismatch',
    'unexpected_response',
    'malformed_response',
  }.contains(code);

  bool _containsRawSqlKey(Object? value) {
    if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is String &&
            const {
              'sql',
              'rawsql',
              'commandtext',
            }.contains(key.replaceAll('_', '').toLowerCase()))
          return true;
        if (_containsRawSqlKey(entry.value)) return true;
      }
    } else if (value is Iterable) {
      return value.any(_containsRawSqlKey);
    }
    return false;
  }

  Future<void> _discard(String sessionId) async {
    final binding = _sessions.remove(sessionId);
    if (binding != null) await binding.transport.close();
  }

  String _newSessionId() => base64Url
      .encode(List<int>.generate(16, (_) => _random.nextInt(256)))
      .replaceAll('=', '');
}

final class SqlServerSessionBinding {
  const SqlServerSessionBinding({
    required this.session,
    required this.hostSessionId,
    required this.identity,
    required this.appPrincipalId,
    required this.appRoleId,
    required this.profile,
    required this.stamp,
    required this.transport,
  });
  final SessionRef session;
  final String hostSessionId;
  final SqlServerAuthenticatedIdentity identity;
  final String appPrincipalId;
  final String? appRoleId;
  final ConnectionProfile profile;
  final SourceGenerationStamp stamp;
  final FramedHostTransport transport;
}
