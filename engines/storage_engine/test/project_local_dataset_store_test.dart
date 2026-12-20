import 'dart:io';

import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('dashboard-import-');
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });
  OperationContext context() => OperationContext(
    correlationId: 'test',
    cancellation: CancellationToken(),
    deadline: DateTime.now().toUtc().add(const Duration(minutes: 2)),
    projectId: 'project',
    principalId: 'alice',
    roleId: 'analyst',
    sourceScope: const ['source'],
  );
  Stream<Map<String, Object?>> rows(
    InputRef input,
    LocalImportFormat format,
    int maxBytes,
    OperationContext context,
  ) async* {
    yield {'name': 'one'};
    yield {'name': 'two'};
  }

  test('publishes complete isolated data and rechecks reads', () async {
    var allowed = true;
    final store = ProjectLocalDatasetStore(
      privateDirectory: directory,
      readInput: rows,
      authorize: (_, _, _, _) async => allowed,
    );
    final ref = await store.importFile(
      input: const InputRef('input'),
      format: LocalImportFormat.csv,
      sourceId: 'source',
      context: context(),
    );
    expect(ref.rows, 2);
    expect(await store.readRows(ref, context()).toList(), [
      {'name': 'one'},
      {'name': 'two'},
    ]);
    allowed = false;
    await expectLater(
      store.readRows(ref, context()).toList(),
      throwsA(isA<LocalDatasetException>()),
    );
  });

  test('removes staging on over-limit and revoked imports', () async {
    var checks = 0;
    final store = ProjectLocalDatasetStore(
      privateDirectory: directory,
      readInput: rows,
      authorize: (_, _, _, _) async => ++checks < 3,
    );
    await expectLater(
      store.importFile(
        input: const InputRef('input'),
        format: LocalImportFormat.csv,
        sourceId: 'source',
        context: context(),
      ),
      throwsA(isA<LocalDatasetException>()),
    );
    expect(
      await directory.list(recursive: true).where((e) => e is File).toList(),
      isEmpty,
    );
    checks = 0;
    await expectLater(
      store.importFile(
        input: const InputRef('input'),
        format: LocalImportFormat.csv,
        sourceId: 'source',
        context: context(),
        rowLimit: 1,
      ),
      throwsA(isA<LocalDatasetException>()),
    );
    expect(
      await directory.list(recursive: true).where((e) => e is File).toList(),
      isEmpty,
    );
  });
}
