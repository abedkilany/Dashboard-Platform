import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_storage_engine/src/project/connection_profile_store_adapter.dart';
import 'package:dashboard_storage_engine/src/project/project_migrations.dart';
import 'package:dashboard_storage_engine/src/project/project_store_adapter.dart';
import 'package:test/test.dart';

import 'project_test_support.dart';

void main() {
  const projectId = 'project-1';
  late MemoryProjectDatabase database;
  late ConnectionProfileStoreAdapter profiles;
  late OperationContext context;

  setUp(() async {
    database = MemoryProjectDatabase();
    final projects = ProjectStoreAdapter(
      database: database,
      migrations: ProjectMigrationRegistry(migrations: const []),
      currentSchemaVersion: 1,
    );
    context = _context(projectId);
    await projects.saveProject(
      const ProjectWrite(
        id: projectId,
        name: 'Finance',
        schemaVersion: 1,
        expectedRevision: null,
        data: {},
      ),
      context,
    );
    profiles = ConnectionProfileStoreAdapter(database);
  });

  test(
    'persists typed options and only the opaque credential reference',
    () async {
      const credential = CredentialReference(
        id: 'vault-id',
        providerId: 'native',
      );
      final saved = await profiles.create(
        ConnectionProfileDraft(
          id: 'sales-db',
          projectId: projectId,
          name: 'Sales',
          providerId: 'postgresql',
          endpoint: Uri.parse('postgres://analytics.example:5432'),
          database: 'sales',
          credential: credential,
          parameters: {
            'ssl': BooleanParameterValue(true),
            'schema': TextParameterValue('public'),
            'optional': null,
          },
        ),
        context,
      );

      expect(saved.revision, 0);
      expect(saved.credential?.id, 'vault-id');
      expect(saved.parameters['ssl'], const BooleanParameterValue(true));
      expect(saved.parameters.containsKey('optional'), isTrue);
      expect((await profiles.getById(saved.id, context))?.database, 'sales');
    },
  );

  test('scopes get, list and delete to the active project', () async {
    final saved = await profiles.create(_draft(), context);
    final otherProject = _context('project-2');

    expect(await profiles.getById(saved.id, otherProject), isNull);
    expect(await profiles.list(otherProject), isEmpty);
    await expectLater(
      profiles.delete(
        saved.id,
        saved.incarnationId,
        saved.revision,
        otherProject,
      ),
      throwsA(
        isA<StorageException>().having(
          (error) => error.code,
          'code',
          StorageErrorCode.notFound,
        ),
      ),
    );
    expect(await profiles.getById(saved.id, context), isNotNull);
  });

  test('requires project scope and rejects a cross-project create', () async {
    await expectLater(
      profiles.list(_context(null)),
      throwsA(isA<StorageException>()),
    );
    await expectLater(
      profiles.create(_draft(projectId: 'other-project'), context),
      throwsA(isA<StorageException>()),
    );
    expect(database.profiles, isEmpty);
  });

  test('profile names are unique within each project', () async {
    await profiles.create(_draft(), context);
    await expectLater(
      profiles.create(
        ConnectionProfileDraft(
          id: 'sales-db-2',
          projectId: projectId,
          name: ' sales ',
          providerId: 'postgresql',
          endpoint: Uri.parse('postgres://analytics.example:5432'),
        ),
        context,
      ),
      throwsA(
        isA<StorageException>().having(
          (error) => error.code,
          'code',
          StorageErrorCode.alreadyExists,
        ),
      ),
    );
    expect(database.profiles.length, 1);
  });

  test('uses optimistic revisions for replace and delete', () async {
    final saved = await profiles.create(_draft(), context);
    final updated = await profiles.replace(
      ConnectionProfile(
        id: saved.id,
        incarnationId: saved.incarnationId,
        projectId: projectId,
        name: saved.name,
        providerId: saved.providerId,
        endpoint: saved.endpoint,
        database: 'sales_next',
        credential: saved.credential,
        parameters: saved.parameters,
        revision: saved.revision + 1,
      ),
      saved.revision,
      context,
    );
    expect(updated.revision, 1);
    expect(updated.database, 'sales_next');
    expect((await profiles.getById(saved.id, context))?.database, 'sales_next');

    await expectLater(
      profiles.delete(saved.id, saved.incarnationId, saved.revision, context),
      throwsA(
        isA<StorageException>().having(
          (error) => error.code,
          'code',
          StorageErrorCode.revisionConflict,
        ),
      ),
    );
    await profiles.delete(
      updated.id,
      updated.incarnationId,
      updated.revision,
      context,
    );
    expect(await profiles.getById(updated.id, context), isNull);
  });

  test('same ID recreation receives a fresh persisted incarnation', () async {
    final first = await profiles.create(_draft(), context);
    await profiles.delete(
      first.id,
      first.incarnationId,
      first.revision,
      context,
    );
    final recreated = await profiles.create(_draft(), context);

    expect(first.incarnationId, isNotEmpty);
    expect(recreated.incarnationId, isNot(first.incarnationId));
    expect(
      (await profiles.getById(first.id, context))?.incarnationId,
      recreated.incarnationId,
    );
    await expectLater(
      profiles.delete(
        first.id,
        first.incarnationId,
        first.revision,
        context,
      ),
      throwsA(
        isA<StorageException>().having(
          (error) => error.code,
          'code',
          StorageErrorCode.revisionConflict,
        ),
      ),
    );
    await expectLater(
      profiles.replace(
        ConnectionProfile(
          id: first.id,
          incarnationId: first.incarnationId,
          projectId: first.projectId,
          name: 'Stale edit',
          providerId: first.providerId,
          endpoint: first.endpoint,
          database: first.database,
          credential: first.credential,
          parameters: first.parameters,
          revision: first.revision + 1,
        ),
        first.revision,
        context,
      ),
      throwsA(
        isA<StorageException>().having(
          (error) => error.code,
          'code',
          StorageErrorCode.revisionConflict,
        ),
      ),
    );
    expect((await profiles.getById(first.id, context))?.name, recreated.name);
    final reopenedStore = ConnectionProfileStoreAdapter(database);
    expect(
      (await reopenedStore.getById(first.id, context))?.incarnationId,
      recreated.incarnationId,
    );
  });

  test(
    'rejects credential text in URI userinfo, query or parameter names',
    () async {
      await expectLater(
        profiles.create(
          ConnectionProfileDraft(
            id: 'uri-secret',
            projectId: projectId,
            name: 'URI secret',
            providerId: 'postgresql',
            endpoint: Uri.parse('postgres://user:password@analytics.example'),
          ),
          context,
        ),
        throwsA(isA<StorageException>()),
      );
      await expectLater(
        profiles.create(
          ConnectionProfileDraft(
            id: 'param-secret',
            projectId: projectId,
            name: 'Parameter secret',
            providerId: 'postgresql',
            endpoint: Uri.parse('postgres://analytics.example'),
            parameters: {'api_key': TextParameterValue('not-persisted')},
          ),
          context,
        ),
        throwsA(isA<StorageException>()),
      );
      expect(database.profiles, isEmpty);
    },
  );
}

ConnectionProfileDraft _draft({String projectId = 'project-1'}) =>
    ConnectionProfileDraft(
      id: 'sales-db',
      projectId: projectId,
      name: 'Sales',
      providerId: 'postgresql',
      endpoint: Uri(scheme: 'postgres', host: 'analytics.example', port: 5432),
      parameters: const {'ssl': BooleanParameterValue(true)},
    );

OperationContext _context(String? projectId) => OperationContext(
  correlationId: 'test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  projectId: projectId,
);
