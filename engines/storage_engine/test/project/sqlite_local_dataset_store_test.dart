import 'dart:io';

import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';

void main() {
  OperationContext context({
    String project = 'project',
    String principal = 'user',
  }) => OperationContext(
    correlationId: 'test',
    cancellation: CancellationToken(),
    deadline: DateTime.now().toUtc().add(const Duration(minutes: 2)),
    projectId: project,
    principalId: principal,
    roleId: 'analyst',
    sourceScope: const ['source'],
  );
  Stream<Map<String, Object?>> input(
    InputRef input,
    LocalImportFormat format,
    int maxBytes,
    OperationContext context,
  ) async* {
    yield {'name': 'first', 'amount': 2};
    yield {'name': 'second', 'amount': 3};
  }

  test(
    'commits and reads only a complete project-scoped SQLite dataset',
    () async {
      final db = _MemorySqlPort();
      final store = SqliteLocalDatasetStore(
        database: db,
        readInput: input,
        authorize: (_, _, _, _) async => true,
      );
      final ref = await store.importFile(
        input: const InputRef('input'),
        format: LocalImportFormat.json,
        sourceId: 'source',
        context: context(),
      );
      expect(ref.rows, 2);
      expect(db.records[ref.id]?.datasetRevision, 1);
      expect(await store.readRows(ref, context()).toList(), [
        {'name': 'first', 'amount': 2},
        {'name': 'second', 'amount': 3},
      ]);
      await expectLater(
        store.readRows(ref, context(project: 'other')).toList(),
        throwsA(isA<LocalDatasetException>()),
      );
    },
  );

  test('Drift binds imported rows and cleans up a cancelled handoff', () async {
    final db = _DatasetDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    var authorizeCalls = 0;
    final store = SqliteLocalDatasetStore(
      database: DriftLocalDatasetSqlPort(db),
      readInput: input,
      authorize: (operation, _, _, context) async {
        if (operation == LocalDatasetOperation.importData &&
            ++authorizeCalls == 3) {
          context.cancellation.cancel();
        }
        return true;
      },
    );
    await expectLater(
      store.importFile(
        input: const InputRef('input'),
        format: LocalImportFormat.json,
        sourceId: 'source',
        context: context(),
      ),
      throwsA(isA<OperationCancelled>()),
    );
    expect(
      await db.customSelect('SELECT * FROM dashboard_local_datasets_v1').get(),
      isEmpty,
    );
    expect(
      await db
          .customSelect('SELECT * FROM dashboard_local_dataset_rows_v1')
          .get(),
      isEmpty,
    );
    final ref = await store.importFile(
      input: const InputRef('input'),
      format: LocalImportFormat.json,
      sourceId: 'source',
      context: context(),
    );
    expect(await store.readRows(ref, context()).toList(), [
      {'name': 'first', 'amount': 2},
      {'name': 'second', 'amount': 3},
    ]);
  });

  test(
    'persists a source owner authority and privacy evidence atomically',
    () async {
      final db = _DatasetDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final port = DriftLocalDatasetSqlPort(db);
      final expected = LocalDatasetSourceAuthorityRecord(
        projectId: 'project',
        sourceId: 'source',
        ownerPrincipalId: 'user',
        ownerRoleId: 'analyst',
        incarnationId: '0123456789abcdef0123456789abcdef',
        privacyEvidenceId: 'abcdef0123456789abcdef0123456789',
        revision: 1,
        label: 'restricted',
        purposeId: 'local-import',
        audienceId: 'owner-only',
      );

      final stored = await port.transaction((transaction) async {
        await transaction.ensureSchema();
        final authority = transaction as LocalDatasetSourceAuthorityTransaction;
        await authority.insertSourceAuthority(expected);
        return authority.findSourceAuthority('project', 'source');
      });

      expect(stored, isA<LocalDatasetSourceAuthorityRecord>());
      expect(stored!.projectId, expected.projectId);
      expect(stored.sourceId, expected.sourceId);
      expect(stored.ownerPrincipalId, expected.ownerPrincipalId);
      expect(stored.ownerRoleId, expected.ownerRoleId);
      expect(stored.incarnationId, expected.incarnationId);
      expect(stored.privacyEvidenceId, expected.privacyEvidenceId);
      expect(stored.revision, 1);
      expect(stored.label, 'restricted');
      expect(stored.purposeId, 'local-import');
      expect(stored.audienceId, 'owner-only');
    },
  );

  test('refuses persistent dataset writes without a protected key', () async {
    final directory = await Directory.systemTemp.createTemp('dataset-key-test');
    addTearDown(() => directory.delete(recursive: true));
    final database = NativeLocalDatasetDatabase.encrypted(
      directory,
      () async => null,
    );
    addTearDown(database.close);
    final store = SqliteLocalDatasetStore(
      database: database.port,
      readInput: input,
      authorize: (_, _, _, _) async => true,
    );
    await expectLater(
      store.importFile(
        input: const InputRef('input'),
        format: LocalImportFormat.json,
        sourceId: 'source',
        context: context(),
      ),
      throwsA(isA<LocalDatasetException>()),
    );
    expect(await directory.list().toList(), isEmpty);
  });

  test(
    'exposes stable typed projection and supports old imports without metadata',
    () async {
      final db = _MemorySqlPort();
      final store = SqliteLocalDatasetStore(
        database: db,
        readInput: input,
        authorize: (_, _, _, _) async => true,
      );
      final ref = await store.importFile(
        input: const InputRef('input'),
        format: LocalImportFormat.json,
        sourceId: 'source',
        context: context(),
      );
      final schema = await store.describe(ref, context());
      final amount = schema.singleWhere((column) => column.name == 'amount');
      expect(amount.logicalType, 'integer');
      final page = await store.readPage(
        ref: ref,
        projection: [amount.id],
        offset: 1,
        limit: 1,
        context: context(),
      );
      expect((page.rows.single.single as IntegerValue).value, 3);
      expect(page.partial, isFalse);
      await expectLater(
        store.readPage(
          ref: ref,
          projection: [amount.id],
          offset: 0,
          limit: 1,
          context: context(project: 'unrelated'),
        ),
        throwsA(isA<LocalDatasetException>()),
      );
    },
  );

  test('rolls back partial input and blocks revoked authorization', () async {
    var permit = true;
    final db = _MemorySqlPort();
    Stream<Map<String, Object?>> tooMany(
      InputRef input,
      LocalImportFormat format,
      int maxBytes,
      OperationContext context,
    ) async* {
      yield {'value': 1};
      yield {'value': 2};
    }

    final store = SqliteLocalDatasetStore(
      database: db,
      readInput: tooMany,
      authorize: (_, _, _, _) async => permit,
    );
    await expectLater(
      store.importFile(
        input: const InputRef('input'),
        format: LocalImportFormat.json,
        sourceId: 'source',
        context: context(),
        rowLimit: 1,
      ),
      throwsA(isA<LocalDatasetException>()),
    );
    expect(db.records, isEmpty);
    final ref = await store.importFile(
      input: const InputRef('input'),
      format: LocalImportFormat.json,
      sourceId: 'source',
      context: context(),
    );
    permit = false;
    await expectLater(
      store.readRows(ref, context()).toList(),
      throwsA(isA<LocalDatasetException>()),
    );
  });
}

final class _MemorySqlPort implements LocalDatasetSqlPort {
  Map<String, LocalDatasetSqlRecord> records = {};
  Map<String, List<String>> rows = {};
  @override
  Future<T> transaction<T>(
    Future<T> Function(LocalDatasetSqlTransaction tx) action,
  ) async {
    final pendingRecords = Map<String, LocalDatasetSqlRecord>.of(records);
    final pendingRows = {
      for (final e in rows.entries) e.key: List<String>.of(e.value),
    };
    final value = await action(_MemoryTx(pendingRecords, pendingRows));
    records = pendingRecords;
    rows = pendingRows;
    return value;
  }
}

final class _MemoryTx implements LocalDatasetSqlTransaction {
  _MemoryTx(this.records, this.rows);
  final Map<String, LocalDatasetSqlRecord> records;
  final Map<String, List<String>> rows;
  @override
  Future<void> ensureSchema() async {}
  @override
  Future<void> insertDataset(LocalDatasetSqlRecord record) async {
    if (records.containsKey(record.id)) throw StateError('duplicate');
    records[record.id] = record;
    rows[record.id] = [];
  }

  @override
  Future<void> insertRow(String datasetId, int index, String json) async {
    final values = rows[datasetId]!;
    if (index != values.length) throw StateError('order');
    values.add(json);
  }

  @override
  Future<void> setRowCount(
    String datasetId,
    String projectId,
    int rowCount,
  ) async {
    final r = records[datasetId];
    if (r == null || r.projectId != projectId) throw StateError('missing');
    records[datasetId] = LocalDatasetSqlRecord(
      id: r.id,
      projectId: r.projectId,
      sourceId: r.sourceId,
      rowCount: rowCount,
      datasetRevision: r.datasetRevision,
      createdAtUtc: r.createdAtUtc,
    );
  }

  @override
  Future<LocalDatasetSqlRecord?> findDataset(
    String id,
    String projectId,
  ) async => records[id]?.projectId == projectId ? records[id] : null;
  @override
  Future<List<String>> readRows(String id, int offset, int limit) async =>
      rows[id]?.skip(offset).take(limit).toList() ?? [];
  @override
  Future<void> deleteDataset(String id, String projectId) async {
    if (records[id]?.projectId == projectId) {
      records.remove(id);
      rows.remove(id);
    }
  }
}

final class _DatasetDatabase extends GeneratedDatabase {
  _DatasetDatabase(QueryExecutor executor) : super(executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
}
