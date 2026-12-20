import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';

import 'drift_local_dataset_sql_port.dart';
import 'local_dataset_sql_port.dart';

/// Owns the dedicated native database and its executor for one app lifetime.
final class NativeLocalDatasetDatabase {
  NativeLocalDatasetDatabase.memory()
    : _database = _LocalDatasetDatabase(
        NativeDatabase.memory(
          setup: (database) => database.execute('PRAGMA temp_store = MEMORY'),
        ),
      );

  /// The host supplies a 256-bit key from protected storage. An unavailable
  /// cipher, missing key or unreadable database fails before any import writes.
  NativeLocalDatasetDatabase.encrypted(
    Directory appPrivateDirectory,
    Future<SecretMaterial?> Function() readKey,
  ) : _database = _LocalDatasetDatabase(
        LazyDatabase(() => _openEncrypted(appPrivateDirectory, readKey)),
      );

  static Future<QueryExecutor> _openEncrypted(
    Directory appPrivateDirectory,
    Future<SecretMaterial?> Function() readKey,
  ) async {
    final key = await readKey();
    if (key == null) throw StateError('Local dataset key unavailable.');
    final bytes = key.exposeForVault();
    key.dispose();
    Database? database;
    try {
      if (bytes.length != 32 || bytes.any((byte) => byte < 0 || byte > 255)) {
        throw StateError('Local dataset key is invalid.');
      }
      final probe = sqlite3.openInMemory();
      try {
        if (probe.select('PRAGMA cipher_version').isEmpty) {
          throw StateError('Encrypted SQLite unavailable.');
        }
      } finally {
        probe.close();
      }
      final directory = Directory.fromUri(
        appPrivateDirectory.absolute.uri.resolve('local-source-data/'),
      );
      await directory.create(recursive: true);
      database = sqlite3.open(
        File.fromUri(directory.uri.resolve('imports-encrypted-v1.sqlite')).path,
      );
      final hex = bytes
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      database.execute('''PRAGMA key = "x'$hex'"''');
      database.execute('PRAGMA temp_store = MEMORY');
      database.select('SELECT count(*) FROM sqlite_master');
      return NativeDatabase.opened(database);
    } on Object {
      database?.close();
      // Do not propagate SQLite exceptions containing the key statement.
      throw StateError('Encrypted local dataset storage unavailable.');
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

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
