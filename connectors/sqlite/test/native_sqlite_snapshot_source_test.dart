import 'dart:io';

import 'package:dashboard_connector_sqlite/sqlite.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _generation = SourceGenerationStamp(
  projectId: 'project',
  profileId: 'profile',
  incarnationId: '0123456789abcdef0123456789abcdef',
  profileRevision: 1,
  sourceId: 'source',
);

void main() {
  test(
    'reads immutable SQLite catalog and bounded projection without writes',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'w02-sqlite-fixture',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File.fromUri(directory.uri.resolve('source.sqlite'));
      final fixture = sqlite3.open(file.path);
      try {
        fixture.execute(
          'CREATE TABLE orders (id INTEGER PRIMARY KEY, label TEXT NOT NULL)',
        );
        fixture.execute(
          "INSERT INTO orders VALUES (3, 'third'), (1, 'first'), (2, 'second')",
        );
        fixture.execute('CREATE VIEW ignored_view AS SELECT id FROM orders');
      } finally {
        fixture.close();
      }
      final before = await file.readAsBytes();
      final profiles = _Profiles(Uri.file(await file.resolveSymbolicLinks()));
      var allowed = true;
      final source = NativeSqliteSnapshotSource(
        profiles: profiles,
        authorize: (_, table, columns, _) async =>
            allowed &&
            (table == null ||
                (table == 'orders' &&
                    columns.length == 1 &&
                    columns.single == 'label')),
      );
      final context = OperationContext(
        correlationId: 'sqlite-fixture',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
        projectId: 'project',
        principalId: 'user',
        roleId: 'analyst',
        sourceScope: const ['source'],
      );
      final catalog = await source.catalog(_generation, context);
      expect(catalog.tables.single.name, 'orders');
      final first = await source.readPage(
        generation: _generation,
        expected: catalog.stamp,
        table: 'orders',
        projection: const ['label'],
        limit: 2,
        context: context,
      );
      expect(first.rows.map((row) => (row.single as TextValue).value), [
        'first',
        'second',
      ]);
      expect(first.nextOffset, 2);
      final second = await source.readPage(
        generation: _generation,
        expected: catalog.stamp,
        table: 'orders',
        projection: const ['label'],
        limit: 1,
        offset: 2,
        context: context,
      );
      expect((second.rows.single.single as TextValue).value, 'third');
      expect(second.nextOffset, isNull);
      expect(await file.readAsBytes(), before);

      final tinyPageBudget = OperationContext(
        correlationId: 'sqlite-budget-fixture',
        cancellation: CancellationToken(),
        deadline: context.deadlineUtc,
        projectId: context.projectId,
        principalId: context.principalId,
        roleId: context.roleId,
        sourceScope: context.sourceScope,
        budget: const ExecutionBudget(
          maxRows: 100,
          maxBytes: 16,
          timeout: Duration(seconds: 5),
          maxConcurrency: 1,
        ),
      );
      await expectLater(
        source.readPage(
          generation: _generation,
          expected: catalog.stamp,
          table: 'orders',
          projection: const ['label'],
          limit: 1,
          context: tinyPageBudget,
        ),
        throwsA(
          isA<SqliteSnapshotException>().having(
            (error) => error.code,
            'code',
            'page_byte_limit',
          ),
        ),
      );

      allowed = false;
      await expectLater(
        source.catalog(_generation, context),
        throwsA(isA<SqliteSnapshotException>()),
      );
    },
  );
}

final class _Profiles implements ConnectionProfilePort {
  _Profiles(Uri endpoint)
    : profile = ConnectionProfile(
        id: 'profile',
        projectId: 'project',
        incarnationId: _generation.incarnationId,
        name: 'fixture',
        providerId: 'sqlite',
        endpoint: endpoint,
        credential: null,
        parameters: const {},
        revision: 1,
      );
  final ConnectionProfile profile;

  @override
  Future<ConnectionProfile?> getById(
    String id,
    OperationContext context,
  ) async => id == profile.id ? profile : null;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
