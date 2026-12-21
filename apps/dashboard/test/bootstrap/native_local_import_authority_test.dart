import 'dart:io';

import 'package:dashboard_app/bootstrap/native_local_import.dart';
import 'package:dashboard_app/bootstrap/source_privacy_router.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'creates one private owner generation and rejects scope or evidence drift',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'local-authority',
      );
      addTearDown(() => directory.delete(recursive: true));
      final context = _context(source: 'local-source');
      final service = NativeLocalImport(
        appPrivateDirectory: directory,
        sourceId: 'local-source',
        ownerContext: context,
        authorize: (_, _, _, operation) async =>
            operation.principalId == 'owner' &&
            operation.roleId == 'importer' &&
            operation.sourceScope.single == 'local-source',
        readEncryptionKey: () async => SecretMaterial([1, 2, 3, 4]),
      );
      addTearDown(service.close);

      final first = await service.initializeSourceAuthority(context);
      final second = await service.initializeSourceAuthority(context);
      final stamp = await service.resolveCurrent(first, context);

      expect(first, second);
      expect(stamp, isNotNull);
      expect(stamp!.label, SourcePrivacyLabel.restricted);
      expect(stamp.purposeId, 'local-import');
      expect(stamp.audienceId, 'owner-only');
      expect(
        await service.resolveCurrent(first, _context(principal: 'other')),
        isNull,
      );
      expect(
        await service.resolveCurrent(first, _context(role: 'viewer')),
        isNull,
      );
      expect(
        await service.resolveCurrent(first, _context(source: 'other-source')),
        isNull,
      );

      final alteredEvidence = SourcePrivacyStamp(
        generation: stamp.generation,
        label: stamp.label,
        policyRevision: stamp.policyRevision,
        labelRevision: stamp.labelRevision,
        purposeId: stamp.purposeId,
        audienceId: stamp.audienceId,
        evidenceId: List<String>.filled(32, 'f').join(),
      );
      final authorization = await service.authorizeMaterialization(
        alteredEvidence,
        context,
      );
      expect(authorization.state, SourcePrivacyAuthorizationState.denied);
    },
  );

  test('privacy router does not route by a colliding profile ID', () async {
    final profiles = _PrivacyAuthority();
    final local = _LocalPrivacyAuthority();
    final router = ProjectSourcePrivacyRouter(
      profiles: profiles,
      localImports: local,
    );

    await router.resolveCurrent(
      _stamp('local-import', 'sql_server:project-1:profile-1'),
      _context(source: 'sql_server:project-1:profile-1'),
    );
    await router.resolveCurrent(
      _stamp('local-import', 'local-source'),
      _context(source: 'local-source'),
    );

    expect(profiles.calls, 1);
    expect(local.calls, 1);
  });
}

SourceGenerationStamp _stamp(String profileId, String sourceId) =>
    SourceGenerationStamp(
      projectId: 'project-1',
      profileId: profileId,
      incarnationId: '0123456789abcdef0123456789abcdef',
      profileRevision: 1,
      sourceId: sourceId,
    );

final class _PrivacyAuthority implements SourcePrivacyAuthority {
  int calls = 0;

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    calls++;
    return null;
  }

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async => const SourcePrivacyAuthorization(
    state: SourcePrivacyAuthorizationState.denied,
    evidenceId: '',
    policyRevision: 0,
  );
}

final class _LocalPrivacyAuthority implements LocalSourcePrivacyAuthority {
  int calls = 0;

  @override
  String get localSourceId => 'local-source';

  @override
  bool ownsGeneration(SourceGenerationStamp generation) =>
      generation.projectId == 'project-1' &&
      generation.sourceId == localSourceId &&
      generation.profileId == 'local-import';

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    calls++;
    return null;
  }

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async => const SourcePrivacyAuthorization(
    state: SourcePrivacyAuthorizationState.denied,
    evidenceId: '',
    policyRevision: 0,
  );
}

OperationContext _context({
  String principal = 'owner',
  String role = 'importer',
  String source = 'local-source',
}) => OperationContext(
  correlationId: 'local-authority-test',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: principal,
  roleId: role,
  sourceScope: <String>[source],
);
