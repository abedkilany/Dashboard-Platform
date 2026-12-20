import 'dart:async';
import 'dart:io';

import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'dashboard_visual_page.dart';
import 'dashboard_w02_app.dart';
import 'local_import_workspace.dart';
import 'native_local_import.dart';
import 'sql_server_w02_composition.dart';

typedef LocalImportHost = ({AuthorizeLocalDataset authorize, String sourceId});

/// Starts the catalog or local imports using the host's authenticated identity
/// and its current project-scoped policies.
Future<void> startDashboardW02({
  required StoragePort storage,
  required ConnectionProfilePort profiles,
  required CredentialVaultPort vault,
  required AuthorizePrivacyPolicyWrite authorizePrivacyWrite,
  required AuthorizeVisualSpecAccess authorizeVisualAccess,
  required String hostExecutablePath,
  required Directory appPrivateDataDirectory,
  required String? profileId,
  required OperationContext Function() newContext,
  LocalImportHost? localImport,
  Future<SecretMaterial?> Function(OperationContext context)?
  readLocalImportKey,
  LoadDashboardVisual? loadVisual,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final context = newContext();
  context.checkActive();

  final importService = localImport == null
      ? null
      : NativeLocalImport(
          appPrivateDirectory: appPrivateDataDirectory,
          authorize: localImport.authorize,
          sourceId: localImport.sourceId,
          ownerContext: context,
          readEncryptionKey: readLocalImportKey == null
              ? null
              : () async {
                  final current = newContext();
                  current.checkActive();
                  if (current.projectId != context.projectId ||
                      current.principalId != context.principalId ||
                      current.roleId != context.roleId ||
                      !current.sourceScope.contains(localImport.sourceId)) {
                    return null;
                  }
                  final key = await readLocalImportKey(current);
                  try {
                    current.checkActive();
                    return key;
                  } on Object {
                    key?.dispose();
                    rethrow;
                  }
                },
        );
  final localWorkspace = importService == null
      ? null
      : LocalImportWorkspace(
          localImport: importService,
          newContext: newContext,
        );
  var handedOff = false;
  SecretMaterial? secret;
  SessionRef? session;
  SqlServerW02Runtime? sql;
  try {
    if (profileId == null) {
      if (localWorkspace == null ||
          context.projectId?.isNotEmpty != true ||
          context.principalId?.isNotEmpty != true ||
          context.roleId?.isNotEmpty != true ||
          !context.sourceScope.contains(localImport!.sourceId)) {
        throw StateError('Current local source is unavailable.');
      }
      runApp(
        _W02ResourceOwner(
          close: importService!.close,
          child: MaterialApp(
            title: 'Dashboard',
            home: Scaffold(
              appBar: AppBar(title: const Text('Import local data')),
              body: localWorkspace,
            ),
          ),
        ),
      );
      handedOff = true;
      return;
    }

    final runtime = sql = SqlServerW02Composition.composeProject(
      storage: storage,
      profiles: profiles,
      authorizePrivacyWrite: authorizePrivacyWrite,
      authorizeVisualAccess: authorizeVisualAccess,
      hostExecutablePath: hostExecutablePath,
      appPrivateDataDirectory: appPrivateDataDirectory,
    );
    final profile = await profiles.getById(profileId, context);
    context.checkActive();
    if (profile == null || profile.projectId != context.projectId) {
      throw StateError('Current connection profile is unavailable.');
    }
    final credential = profile.credential;
    if (credential != null) secret = await vault.read(credential, context);
    context.checkActive();
    final result = await runtime.connector.connect(profile, secret, context);
    if (result is! EngineSuccess<SessionRef>) {
      throw StateError('SQL Server connection is unavailable.');
    }
    final ownedSession = session = result.value;
    final generation = await runtime.sessions.generationForSession(
      ownedSession,
      context,
    );
    if (generation == null || generation.sourceId == null) {
      throw StateError('Current source generation is unavailable.');
    }
    context.checkActive();
    runApp(
      _W02ResourceOwner(
        close: () async {
          try {
            await _closeSql(runtime, ownedSession, newContext);
          } finally {
            await importService?.close();
          }
        },
        child: DashboardW02App(
          runtime: runtime,
          session: ownedSession,
          generation: generation,
          profileId: profileId,
          newContext: newContext,
          localImport: localWorkspace,
          loadVisual: loadVisual,
        ),
      ),
    );
    handedOff = true;
  } finally {
    secret?.dispose();
    if (!handedOff) {
      try {
        if (session != null) await _closeSql(sql!, session, newContext);
      } finally {
        await importService?.close();
      }
    }
  }
}

Future<void> _closeSql(
  SqlServerW02Runtime runtime,
  SessionRef session,
  OperationContext Function() newContext,
) async {
  try {
    final closed = await runtime.connector.close(session, newContext());
    if (closed is EngineSuccess<void>) return;
  } on Object {
    // Closing an owned host must still work after the app identity expired.
  }
  await runtime.sessions.discard(session.value);
}

final class _W02ResourceOwner extends StatefulWidget {
  const _W02ResourceOwner({required this.child, required this.close});

  final Widget child;
  final Future<void> Function() close;

  @override
  State<_W02ResourceOwner> createState() => _W02ResourceOwnerState();
}

final class _W02ResourceOwnerState extends State<_W02ResourceOwner>
    with WidgetsBindingObserver {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    unawaited(
      widget.close().catchError((Object _) {
        // Cleanup is best-effort if the host process has already detached.
      }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) _close();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
