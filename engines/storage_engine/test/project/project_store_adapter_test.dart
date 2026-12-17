import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_storage_engine/src/project/project_database.dart';
import 'package:dashboard_storage_engine/src/project/project_migrations.dart';
import 'package:dashboard_storage_engine/src/project/project_store_adapter.dart';
import 'package:test/test.dart';

import 'project_test_support.dart';

void main() {
  late MemoryProjectDatabase database;
  late ProjectStoreAdapter storage;
  late OperationContext context;

  setUp(() {
    database = MemoryProjectDatabase();
    storage = ProjectStoreAdapter(
      database: database,
      migrations: ProjectMigrationRegistry(migrations: const []),
      currentSchemaVersion: 1,
    );
    context = OperationContext(
      correlationId: 'test',
      cancellation: CancellationToken(),
      deadline: DateTime.utc(2030),
    );
  });

  test(
    'creates and reopens a project with a revisioned metadata snapshot',
    () async {
      final created = await storage.saveProject(
        const ProjectWrite(
          id: 'project-1',
          name: 'Finance',
          schemaVersion: 1,
          expectedRevision: null,
          data: {
            'selectedProfileIds': ['profile-1'],
          },
        ),
        context,
      );

      expect(created.revision, 0);
      final reopened = await storage.readProject('project-1', context);
      expect(reopened?.data['selectedProfileIds'], ['profile-1']);
      expect(reopened?.revision, 0);
    },
  );

  test(
    'preserves model revision and typed project references on reopen',
    () async {
      await storage.saveProject(
        const ProjectWrite(
          id: 'project-1',
          name: 'Finance',
          schemaVersion: 1,
          expectedRevision: null,
          data: {},
          modelRevision: 12,
          refs: [ProjectReference(kind: 'connection-profile', id: 'profile-1')],
        ),
        context,
      );
      final reopened = await storage.readProject('project-1', context);
      expect(reopened?.modelRevision, 12);
      expect(reopened?.refs.single.kind, 'connection-profile');
      expect(reopened?.refs.single.id, 'profile-1');
    },
  );

  test(
    'failed revision update leaves previous stored revision intact',
    () async {
      await storage.saveProject(
        const ProjectWrite(
          id: 'project-1',
          name: 'Finance',
          schemaVersion: 1,
          expectedRevision: null,
          data: {'theme': 'light'},
        ),
        context,
      );

      await expectLater(
        storage.saveProject(
          const ProjectWrite(
            id: 'project-1',
            name: 'Changed',
            schemaVersion: 1,
            expectedRevision: 9,
            data: {'theme': 'dark'},
          ),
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
      expect(
        (await storage.readProject('project-1', context))?.name,
        'Finance',
      );
    },
  );

  test('rejects newer schema without modifying the stored record', () async {
    database.rows['future'] = StoredProject(
      id: 'future',
      name: 'Future',
      schemaVersion: 2,
      revision: 4,
      updatedAt: DateTime.utc(2026),
      data: const {},
    );

    await expectLater(
      storage.readProject('future', context),
      throwsA(
        isA<StorageException>().having(
          (error) => error.code,
          'code',
          StorageErrorCode.unsupportedSchema,
        ),
      ),
    );
    expect(database.rows['future']?.revision, 4);
    expect(database.rows['future']?.schemaVersion, 2);
  });

  test(
    'migrates a supported older project within the open transaction',
    () async {
      storage = ProjectStoreAdapter(
        database: database,
        migrations: ProjectMigrationRegistry(
          migrations: [_AddWorkspaceMigration()],
        ),
        currentSchemaVersion: 2,
      );
      database.rows['legacy'] = StoredProject(
        id: 'legacy',
        name: 'Legacy',
        schemaVersion: 1,
        revision: 7,
        updatedAt: DateTime.utc(2025),
        data: const {'theme': 'light'},
      );

      final opened = await storage.readProject('legacy', context);
      expect(opened?.schemaVersion, 2);
      expect(opened?.revision, 8);
      expect(opened?.data['workspace'], 'default');
      expect(database.rows['legacy']?.schemaVersion, 2);
    },
  );

  test('rejects secret-bearing project fields before persistence', () async {
    await expectLater(
      storage.saveProject(
        const ProjectWrite(
          id: 'project-1',
          name: 'Finance',
          schemaVersion: 1,
          expectedRevision: null,
          data: {
            'source': {'password': 'never-persist'},
          },
        ),
        context,
      ),
      throwsA(isA<StorageException>()),
    );
    expect(database.rows, isEmpty);
  });
}

final class _AddWorkspaceMigration implements ProjectDataMigration {
  @override
  int get fromVersion => 1;
  @override
  int get toVersion => 2;
  @override
  Map<String, Object?> migrate(Map<String, Object?> data) => {
    ...data,
    'workspace': 'default',
  };
}
