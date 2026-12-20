import 'package:dashboard_security_engine/security_engine.dart';
import 'package:test/test.dart';

void main() {
  const generation = SourceGenerationStamp(
    projectId: 'project',
    profileId: 'profile',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: 'source',
  );
  OperationContext context({
    String principal = 'alice',
    String role = 'analyst',
    String project = 'project',
  }) => OperationContext(
    correlationId: 'test',
    cancellation: CancellationToken(),
    deadline: DateTime.now().toUtc().add(const Duration(minutes: 5)),
    projectId: project,
    principalId: principal,
    roleId: role,
    sourceScope: const ['source'],
  );
  ProjectSourcePrivacyRule rule(int revision, {bool revoked = false}) =>
      ProjectSourcePrivacyRule(
        generation: generation,
        label: SourcePrivacyLabel.internal,
        purposeId: 'dashboard-read',
        audienceId: 'analysts',
        revision: revision,
        readers: revoked
            ? const []
            : const [(principalId: 'alice', roleId: 'analyst')],
      );

  test(
    'persists scoped rules and rechecks current grants and profile',
    () async {
      final storage = _Storage();
      final profiles = _Profiles();
      var allowWrites = true;
      final authority = ProjectSourcePrivacyAuthority(
        storage: storage,
        profiles: profiles,
        authorizeWrite: (_, _) async => allowWrites,
      );
      final ctx = context();
      expect(await authority.resolveCurrent(generation, ctx), isNull);
      await authority.save(
        rule: rule(1),
        expectedRuleRevision: null,
        expectedProjectRevision: 0,
        context: ctx,
      );
      final stamp = (await authority.resolveCurrent(generation, ctx))!;
      expect(
        (await authority.authorizeMaterialization(stamp, ctx)).state,
        SourcePrivacyAuthorizationState.granted,
      );
      expect(
        await authority.resolveCurrent(generation, context(principal: 'bob')),
        isNull,
      );
      expect(
        await authority.resolveCurrent(generation, context(role: 'other')),
        isNull,
      );
      expect(
        await authority.resolveCurrent(generation, context(project: 'other')),
        isNull,
      );
      await authority.save(
        rule: rule(2, revoked: true),
        expectedRuleRevision: 1,
        expectedProjectRevision: 1,
        context: ctx,
      );
      expect(
        (await authority.authorizeMaterialization(stamp, ctx)).state,
        isNot(SourcePrivacyAuthorizationState.granted),
      );
      allowWrites = false;
      await expectLater(
        authority.save(
          rule: rule(3),
          expectedRuleRevision: 2,
          expectedProjectRevision: 2,
          context: ctx,
        ),
        throwsStateError,
      );
      allowWrites = true;
      await authority.save(
        rule: rule(3),
        expectedRuleRevision: 2,
        expectedProjectRevision: 2,
        context: ctx,
      );
      profiles.revision = 2;
      expect(await authority.resolveCurrent(generation, ctx), isNull);
    },
  );

  test('rejects stale writes without modifying the project', () async {
    final storage = _Storage();
    final authority = ProjectSourcePrivacyAuthority(
      storage: storage,
      profiles: _Profiles(),
      authorizeWrite: (_, _) async => true,
    );
    await authority.save(
      rule: rule(1),
      expectedRuleRevision: null,
      expectedProjectRevision: 0,
      context: context(),
    );
    await expectLater(
      authority.save(
        rule: rule(2),
        expectedRuleRevision: 1,
        expectedProjectRevision: 0,
        context: context(),
      ),
      throwsStateError,
    );
    expect(storage.document.revision, 1);
  });
}

final class _Profiles implements ConnectionProfilePort {
  int revision = 1;
  @override
  Future<ConnectionProfile?> getById(
    String id,
    OperationContext context,
  ) async => ConnectionProfile(
    id: id,
    projectId: 'project',
    name: 'test',
    incarnationId: '0123456789abcdef0123456789abcdef',
    providerId: 'sql-server',
    endpoint: Uri.parse('tcp://localhost'),
    credential: null,
    parameters: const {},
    revision: revision,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Storage implements StoragePort {
  ProjectDocument document = ProjectDocument(
    id: 'project',
    name: 'test',
    schemaVersion: 1,
    revision: 0,
    updatedAt: DateTime.utc(2025),
    data: const {},
  );

  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async => id == document.id ? document : null;

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) async {
    if (write.expectedRevision != document.revision)
      throw StateError('Conflict');
    document = ProjectDocument(
      id: write.id,
      name: write.name,
      schemaVersion: write.schemaVersion,
      revision: document.revision + 1,
      updatedAt: DateTime.now().toUtc(),
      data: write.data,
    );
    return document;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
