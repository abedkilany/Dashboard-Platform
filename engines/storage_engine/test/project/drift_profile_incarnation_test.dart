import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_storage_engine/src/project/connection_profile_store_adapter.dart';
import 'package:dashboard_storage_engine/src/project/drift_project_database.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';

// A real SQLite executor with hand-authored DDL; no generated table classes.
final class _Database extends GeneratedDatabase {
  _Database(QueryExecutor executor) : super(executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
}

void main() {
  test('legacy row backfill persists across actual SQLite reopen', () async {
    final directory = await Directory.systemTemp.createTemp('dashboard-gen-');
    addTearDown(() async {
      await directory.delete(recursive: true);
    });
    final file = File('${directory.path}/project.sqlite');
    final initial = _Database(NativeDatabase(file));
    try {
      await DriftProjectDatabase(initial).ensureSchema();
      await initial.customStatement(
        'INSERT INTO dashboard_projects '
        '(id, name, schema_version, revision, updated_at_utc, data_json) '
        "VALUES ('p', 'Project', 1, 0, '2026-01-01T00:00:00Z', '{}')",
      );
      await initial.customStatement('DROP TABLE dashboard_connection_profiles');
      await initial.customStatement('''
        CREATE TABLE dashboard_connection_profiles (
          project_id TEXT NOT NULL, id TEXT NOT NULL,
          name TEXT NOT NULL, name_key TEXT NOT NULL,
          provider_id TEXT NOT NULL, endpoint_uri TEXT NOT NULL,
          database_name TEXT, credential_id TEXT, credential_provider_id TEXT,
          parameters_json TEXT NOT NULL, revision INTEGER NOT NULL,
          PRIMARY KEY (project_id, id),
          FOREIGN KEY (project_id) REFERENCES dashboard_projects(id)
            ON DELETE CASCADE
        )
      ''');
      await initial.customStatement(
        'INSERT INTO dashboard_connection_profiles '
        '(project_id, id, name, name_key, provider_id, endpoint_uri, '
        'parameters_json, revision) '
        "VALUES ('p', 'db', 'Sales', 'sales', 'postgresql', "
        "'postgres://example.test:5432', '{}', 0)",
      );
    } finally {
      await initial.close();
    }

    final context = OperationContext(
      correlationId: 'drift-backfill',
      cancellation: CancellationToken(),
      deadline: DateTime.utc(2099),
      projectId: 'p',
    );
    final migrated = _Database(NativeDatabase(file));
    late ConnectionProfile old;
    try {
      final profiles = ConnectionProfileStoreAdapter(
        DriftProjectDatabase(migrated),
      );
      old = (await profiles.getById('db', context))!;
      expect(isValidProfileIncarnationId(old.incarnationId), isTrue);
    } finally {
      await migrated.close();
    }

    final reopened = _Database(NativeDatabase(file));
    try {
      final database = DriftProjectDatabase(reopened);
      final profiles = ConnectionProfileStoreAdapter(database);
      expect(
        (await profiles.getById('db', context))?.incarnationId,
        old.incarnationId,
      );
      await profiles.delete(
        old.id,
        old.incarnationId,
        old.revision,
        context,
      );
      final fresh = await profiles.create(
        ConnectionProfileDraft(
          id: old.id,
          projectId: old.projectId,
          name: 'Recreated',
          providerId: old.providerId,
          endpoint: old.endpoint,
        ),
        context,
      );
      expect(fresh.incarnationId, isNot(old.incarnationId));
      // Check final SQL predicates independently of the adapter's early guard.
      final staleEdit = ConnectionProfile(
        id: old.id,
        incarnationId: old.incarnationId,
        projectId: old.projectId,
        name: 'Stale edit',
        providerId: old.providerId,
        endpoint: old.endpoint,
        credential: old.credential,
        parameters: old.parameters,
        revision: old.revision + 1,
      );
      await database.transaction((tx) async {
        expect(
          await tx.replaceProfile(staleEdit, expectedRevision: old.revision),
          isFalse,
        );
        expect(
          await tx.removeProfile(
            old.projectId,
            old.id,
            expectedIncarnationId: old.incarnationId,
            expectedRevision: old.revision,
          ),
          isFalse,
        );
      });
      await expectLater(
        profiles.delete(old.id, old.incarnationId, old.revision, context),
        throwsA(isA<StorageException>()),
      );
      final persisted = (await profiles.getById('db', context))!;
      expect(persisted.incarnationId, fresh.incarnationId);
      expect(persisted.name, 'Recreated');
      expect(persisted.revision, fresh.revision);
    } finally {
      await reopened.close();
    }
  });
}
