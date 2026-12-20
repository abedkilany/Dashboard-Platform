import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'drift_local_dataset_sql_port.dart';
import 'local_dataset_sql_port.dart';

/// Owns the dedicated native database and its executor for one app lifetime.
final class NativeLocalDatasetDatabase {
  NativeLocalDatasetDatabase(Directory appPrivateDirectory)
    : _database = _LocalDatasetDatabase(
        LazyDatabase(() async {
          final directory = Directory.fromUri(
            appPrivateDirectory.absolute.uri.resolve('local-source-data/'),
          );
          await directory.create(recursive: true);
          return NativeDatabase.createInBackground(
            File.fromUri(directory.uri.resolve('imports-v1.sqlite')),
          );
        }),
      );

  final _LocalDatasetDatabase _database;

  LocalDatasetSqlPort get port => DriftLocalDatasetSqlPort(_database);

  Future<void> close() => _database.close();
}

final class _LocalDatasetDatabase extends GeneratedDatabase {
  _LocalDatasetDatabase(QueryExecutor executor) : super(executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
}
