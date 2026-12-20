import 'dart:async';
import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:flutter/widgets.dart';

import 'dashboard_w02_app.dart';
import 'sql_server_w02_composition.dart';

/// Starts the catalog with the host's authenticated identity and protected
/// stores. The host must supply current, project-scoped authorization policies.
Future<void> startDashboardW02({
  required StoragePort storage,
  required ConnectionProfilePort profiles,
  required CredentialVaultPort vault,
  required AuthorizePrivacyPolicyWrite authorizePrivacyWrite,
  required AuthorizeVisualSpecAccess authorizeVisualAccess,
  required String hostExecutablePath,
  required Directory appPrivateDataDirectory,
  required String profileId,
  required OperationContext Function() newContext,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = SqlServerW02Composition.composeProject(
    storage: storage, profiles: profiles,
    authorizePrivacyWrite: authorizePrivacyWrite,
    authorizeVisualAccess: authorizeVisualAccess,
    hostExecutablePath: hostExecutablePath,
    appPrivateDataDirectory: appPrivateDataDirectory,
  );
  final context = newContext();
  final profile = await profiles.getById(profileId, context);
  context.checkActive();
  if (profile == null || profile.projectId != context.projectId) {
    throw StateError('Current connection profile is unavailable.');
  }
  SecretMaterial? secret;
  SessionRef? session;
  try {
    final credential = profile.credential;
    if (credential != null) secret = await vault.read(credential, context);
    context.checkActive();
    final result = await runtime.connector.connect(profile, secret, context);
    if (result is! EngineSuccess<SessionRef>) {
      throw StateError('SQL Server connection is unavailable.');
    }
    session = result.value;
    final generation = await runtime.sessions.generationForSession(session, context);
    if (generation == null || generation.sourceId == null) {
      throw StateError('Current source generation is unavailable.');
    }
    context.checkActive();
    runApp(_SessionOwner(
      runtime: runtime, session: session, generation: generation,
      profileId: profileId, newContext: newContext,
    ));
    session = null;
  } finally {
    secret?.dispose();
    if (session != null) {
      await runtime.connector.close(session, context);
    }
  }
}

final class _SessionOwner extends StatefulWidget {
  const _SessionOwner({
    required this.runtime, required this.session, required this.generation,
    required this.profileId, required this.newContext,
  });
  final SqlServerW02Runtime runtime;
  final SessionRef session;
  final SourceGenerationStamp generation;
  final String profileId;
  final OperationContext Function() newContext;

  @override
  State<_SessionOwner> createState() => _SessionOwnerState();
}

final class _SessionOwnerState extends State<_SessionOwner> with WidgetsBindingObserver {
  bool closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void closeSession() {
    if (closed) return;
    closed = true;
    final runtime = widget.runtime;
    final session = widget.session;
    final newContext = widget.newContext;
    unawaited(Future<void>(() async {
      try {
        await runtime.connector.close(session, newContext());
      } on Object {
        // The host also owns process shutdown on application exit.
      }
    }));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) closeSession();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    closeSession();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DashboardW02App(
    runtime: widget.runtime, session: widget.session, generation: widget.generation,
    profileId: widget.profileId, newContext: widget.newContext,
  );
}
