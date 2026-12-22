import 'package:dashboard_connector_sql_server/sql_server.dart'
    show SqlServerTlsExceptionConsent;
import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../sql_server_w02_composition.dart';

typedef RequestProjectSqlServerTlsConsent =
    Future<SqlServerTlsExceptionConsent?> Function(
      ConnectionProfile profile,
      OperationContext context,
    );

abstract interface class ProjectSqlServerSessionLifecycle {
  Future<EngineResult<SessionRef>> connect(
    ConnectionProfile profile,
    SecretMaterial? secret,
    OperationContext context, {
    required bool requestCertificatePin,
  });

  Future<SourceGenerationStamp?> generationForSession(
    SessionRef session,
    OperationContext context,
  );

  Future<EngineResult<void>> closeSession(
    SessionRef session,
    OperationContext context,
  );

  bool approveTlsConsent(
    ConnectionProfile profile,
    SqlServerTlsExceptionConsent consent,
    OperationContext context,
  );

  void invalidateSession(
    ProjectSqlServerBinding binding,
    OperationContext context,
  );
}

final class RuntimeProjectSqlServerSessionLifecycle
    implements ProjectSqlServerSessionLifecycle {
  const RuntimeProjectSqlServerSessionLifecycle(this.runtime);

  final SqlServerW02Runtime runtime;

  @override
  Future<EngineResult<SessionRef>> connect(
    ConnectionProfile profile,
    SecretMaterial? secret,
    OperationContext context, {
    required bool requestCertificatePin,
  }) => runtime.connector.connect(
    profile,
    secret,
    context,
    requestCertificatePin: requestCertificatePin,
  );

  @override
  Future<SourceGenerationStamp?> generationForSession(
    SessionRef session,
    OperationContext context,
  ) => runtime.sessions.generationForSession(session, context);

  @override
  Future<EngineResult<void>> closeSession(
    SessionRef session,
    OperationContext context,
  ) async {
    late final EngineResult<void> result;
    try {
      result = await runtime.sessions.close(session, context);
    } on OperationCancelled {
      await _discard(session);
      rethrow;
    } on OperationDeadlineExceeded {
      await _discard(session);
      rethrow;
    } on Object {
      await _discard(session);
      return const EngineResult<void>.failure(
        EngineFailure(
          code: 'provider_close_failed',
          message:
              'SQL Server session transport was discarded after close failure.',
          retryable: true,
        ),
      );
    }
    if (result is EngineFailed<void>) {
      // `close` can fail before removing an invalid caller binding. The pool
      // already removed and invalidated its exact owned binding, so discard
      // only that opaque session as the final transport cleanup.
      await _discard(session);
    }
    return result;
  }

  Future<void> _discard(SessionRef session) async {
    try {
      await runtime.sessions.discard(session.value);
    } on Object {
      // The registry removes the exact opaque session before closing transport.
    }
  }

  @override
  bool approveTlsConsent(
    ConnectionProfile profile,
    SqlServerTlsExceptionConsent consent,
    OperationContext context,
  ) => runtime.tlsConsentDecisions.approve(profile, consent, context);

  @override
  void invalidateSession(
    ProjectSqlServerBinding binding,
    OperationContext context,
  ) {
    runtime.queryPlans.invalidateSession(binding.session, binding.generation);
    runtime.previews.invalidateSession(binding.session, binding.generation);
    runtime.results.invalidateSession(
      session: binding.session,
      generation: binding.generation,
      context: context,
    );
    runtime.cache.invalidateProfile(
      binding.profile.projectId,
      binding.profile.id,
    );
  }
}

final class ProjectSqlServerBinding {
  const ProjectSqlServerBinding({
    required this.profile,
    required this.principalId,
    required this.roleId,
    required this.sourceId,
    required this.generation,
    required this.session,
  });

  final ConnectionProfile profile;
  final String principalId;
  final String? roleId;
  final String sourceId;
  final SourceGenerationStamp generation;
  final SessionRef session;
}

/// Owns independent SQL Server sessions keyed by exact profile generation.
/// Credentials are read only for connect and disposed before this call returns.
final class ProjectSqlServerSessionPool {
  ProjectSqlServerSessionPool({
    required this.lifecycle,
    required this.profiles,
    required this.vault,
    this.requestTlsConsent,
    ProjectSqlServerBinding? initial,
  }) {
    if (initial != null) _bindings[initial.sourceId] = initial;
  }

  final ProjectSqlServerSessionLifecycle lifecycle;
  final ConnectionProfilePort profiles;
  final CredentialVaultPort vault;
  final RequestProjectSqlServerTlsConsent? requestTlsConsent;
  final Map<String, ProjectSqlServerBinding> _bindings = {};
  bool _closed = false;

  Future<List<ConnectionProfile>> listProfiles(OperationContext context) async {
    _ensureOpen();
    context.checkActive();
    final profiles = await this.profiles.list(context);
    context.checkActive();
    return List<ConnectionProfile>.unmodifiable(
      profiles.where(
        (profile) =>
            profile.providerId == 'sql_server' &&
            profile.projectId == context.projectId &&
            profile.revision > 0 &&
            isValidProfileIncarnationId(profile.incarnationId),
      ),
    );
  }

  Future<ProjectSqlServerBinding?> connect(
    String profileId,
    OperationContext parent,
  ) async {
    _ensureOpen();
    parent.checkActive();
    if (profileId.isEmpty ||
        parent.projectId?.isNotEmpty != true ||
        parent.principalId?.isNotEmpty != true ||
        parent.roleId?.isNotEmpty != true) {
      return null;
    }
    final listed = await listProfiles(parent);
    final candidate = listed.where((profile) => profile.id == profileId);
    if (candidate.length != 1) return null;
    final profile = await profiles.getById(profileId, parent);
    parent.checkActive();
    if (profile == null ||
        profile.id != candidate.single.id ||
        profile.providerId != 'sql_server' ||
        profile.projectId != parent.projectId ||
        profile.incarnationId != candidate.single.incarnationId ||
        profile.revision != candidate.single.revision) {
      return null;
    }
    final sourceId = _sourceId(profile);
    if (!parent.sourceScope.contains(sourceId)) return null;
    final existing = await current(profileId, parent);
    if (existing != null) return existing;
    final context = _childContext(parent, sourceId);
    final credential = profile.credential;
    SecretMaterial? secret;
    SessionRef? opened;
    try {
      var requestCertificatePin = false;
      final requestConsent = requestTlsConsent;
      if (requestConsent != null) {
        final consent = await requestConsent(profile, context);
        context.checkActive();
        if (consent != null) requestCertificatePin = true;
        if (consent != null &&
            !lifecycle.approveTlsConsent(profile, consent, context)) {
          return null;
        }
      }
      if (credential != null) {
        if (credential.providerId != profile.providerId ||
            credential.id.isEmpty) {
          return null;
        }
        secret = await vault.read(credential, context);
        context.checkActive();
      }
      final result = await lifecycle.connect(
        profile,
        secret,
        context,
        requestCertificatePin: requestCertificatePin,
      );
      if (result is! EngineSuccess<SessionRef>) return null;
      opened = result.value;
      context.checkActive();
      final generation = await lifecycle.generationForSession(
        result.value,
        context,
      );
      context.checkActive();
      if (generation == null || generation.sourceId != sourceId) {
        return null;
      }
      final binding = ProjectSqlServerBinding(
        profile: profile,
        principalId: parent.principalId!,
        roleId: parent.roleId,
        sourceId: sourceId,
        generation: generation,
        session: result.value,
      );
      if (_closed || _bindings.containsKey(sourceId)) return null;
      _bindings[sourceId] = binding;
      opened = null;
      return binding;
    } finally {
      secret?.dispose();
      if (opened != null) await lifecycle.closeSession(opened, context);
    }
  }

  Future<ProjectSqlServerBinding?> current(
    String profileId,
    OperationContext parent,
  ) async {
    _ensureOpen();
    parent.checkActive();
    final matches = _bindings.values.where(
      (binding) => binding.profile.id == profileId,
    );
    if (matches.length != 1) return null;
    final binding = matches.single;
    if (parent.projectId != binding.profile.projectId ||
        !parent.sourceScope.contains(binding.sourceId)) return null;
    final context = _childContext(parent, binding.sourceId);
    if (parent.principalId != binding.principalId ||
        parent.roleId != binding.roleId) {
      await _closeBinding(binding, context);
      return null;
    }
    final profile = await profiles.getById(profileId, context);
    context.checkActive();
    final generation = await lifecycle.generationForSession(
      binding.session,
      context,
    );
    if (profile == null ||
        profile.providerId != 'sql_server' ||
        profile.projectId != binding.profile.projectId ||
        profile.incarnationId != binding.profile.incarnationId ||
        profile.revision != binding.profile.revision ||
        generation != binding.generation) {
      await _closeBinding(binding, context);
      return null;
    }
    return binding;
  }

  Future<void> closeProfile(String profileId, OperationContext parent) async {
    _ensureOpen();
    final matches = _bindings.values
        .where((binding) => binding.profile.id == profileId)
        .toList(growable: false);
    for (final binding in matches) {
      if (parent.projectId != binding.profile.projectId ||
          !parent.sourceScope.contains(binding.sourceId)) continue;
      final context = _childContext(parent, binding.sourceId);
      if (parent.principalId != binding.principalId ||
          parent.roleId != binding.roleId) {
        // Identity drift is cleanup, not a close operation performed on
        // another user's live session. The opaque session is invalidated and
        // discarded without exposing its profile state.
        await _closeBinding(binding, context);
        continue;
      }
      await _closeBinding(binding, context);
    }
  }

  Future<void> closeAll(OperationContext Function() newContext) async {
    if (_closed) return;
    _closed = true;
    var failed = false;
    for (final binding in _bindings.values.toList(growable: false)) {
      // Final project cleanup is allowed to revoke already-owned sessions
      // even when the interactive authorization session has expired. This
      // context is never used to acquire a credential or read a source.
      final owner = OperationContext(
        correlationId: 'project-session-cleanup',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(seconds: 30)),
        projectId: binding.profile.projectId,
        principalId: binding.principalId,
        roleId: binding.roleId,
        sourceScope: [binding.sourceId],
      );
      try {
        await _closeBinding(binding, owner);
      } on Object {
        failed = true;
      }
    }
    if (failed) throw StateError('Project session cleanup was incomplete.');
  }

  Future<void> _closeBinding(
    ProjectSqlServerBinding binding,
    OperationContext context,
  ) async {
    if (!identical(_bindings[binding.sourceId], binding)) return;
    _bindings.remove(binding.sourceId);
    try {
      lifecycle.invalidateSession(binding, context);
    } finally {
      await lifecycle.closeSession(binding.session, context);
    }
  }

  static String _sourceId(ConnectionProfile profile) =>
      'sql_server:${profile.projectId}:${profile.id}:${profile.incarnationId}';

  static OperationContext _childContext(
    OperationContext parent,
    String sourceId,
  ) {
    parent.checkActive();
    if (sourceId.isEmpty || sourceId.contains('\u0000')) {
      throw StateError('SQL Server source identity is unavailable.');
    }
    return OperationContext(
      correlationId: parent.correlationId,
      requestId: parent.requestId,
      cancellation: parent.cancellation,
      deadline: parent.deadline,
      projectId: parent.projectId,
      principalId: parent.principalId,
      roleId: parent.roleId,
      sourceScope: <String>[sourceId],
      budget: parent.budget,
      modelRevision: parent.modelRevision,
    );
  }

  void _ensureOpen() {
    if (_closed) throw StateError('SQL Server project session pool is closed.');
  }
}
