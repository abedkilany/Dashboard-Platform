import 'dart:io';

import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// Owns the app-private, durable project metadata database for this process.
/// Source rows and credential material are stored through separate adapters.
final class DurableProjectStore {
  DurableProjectStore._(this._database, DriftProjectDatabase projectDatabase)
    : storage = ProjectStoreAdapter(
        database: projectDatabase,
        migrations: ProjectMigrationRegistry(migrations: const []),
        currentSchemaVersion: 1,
      ),
      profiles = ConnectionProfileStoreAdapter(projectDatabase);

  final _ProjectMetadataDatabase _database;
  final StoragePort storage;
  final ConnectionProfilePort profiles;
  bool _closed = false;

  /// Opens private project metadata under the caller-selected app data root.
  static Future<DurableProjectStore> open({
    required Directory appPrivateDataDirectory,
  }) async {
    final directory = Directory.fromUri(
      appPrivateDataDirectory.absolute.uri.resolve('project-metadata/'),
    );
    await directory.create(recursive: true);
    final file = File.fromUri(
      directory.uri.resolve('dashboard-projects.sqlite'),
    );
    final database = _ProjectMetadataDatabase(NativeDatabase(file));
    final projectDatabase = DriftProjectDatabase(database);
    try {
      await projectDatabase.ensureSchema();
      return DurableProjectStore._(database, projectDatabase);
    } on Object {
      await database.close();
      rethrow;
    }
  }

  /// Closes the one durable database this host owns.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _database.close();
  }
}

final class _ProjectMetadataDatabase extends GeneratedDatabase {
  _ProjectMetadataDatabase(QueryExecutor executor) : super(executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
}
