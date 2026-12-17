import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/catalog/catalog_preview_service.dart';
import 'catalog_test_support.dart';

void main() {
  group('CatalogPreviewService', () {
    test('rejects a page above the bounded row limit', () async {
      final discovery = TestDiscovery();
      final service = _service(discovery);

      final results = await service
          .preview(
            profileId: 'profile-1',
            generation: testGeneration,
            session: const SessionRef('session-1'),
            databaseId: 'database-1',
            tableId: 'table-1',
            projection: _projection,
            page: const PageRequest(limit: 101),
            context: testContext(),
          )
          .toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryBatch>>());
      expect(discovery.previewCalls, 0);
    });

    test('delivers a typed bounded page under the current schema and grants',
        () async {
      final batch = QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(
            id: 'column-1',
            name: 'OrderId',
            logicalType: 'integer',
            nullable: false,
          ),
        ],
        rows: const <List<TypedValue>>[<TypedValue>[IntegerValue(42)]],
        partial: true,
      );
      final service = _service(
        TestDiscovery(Stream.value(EngineResult<QueryBatch>.success(batch))),
      );

      final results = await service
          .preview(
            profileId: 'profile-1',
            generation: testGeneration,
            session: const SessionRef('session-1'),
            databaseId: 'database-1',
            tableId: 'table-1',
            projection: _projection,
            page: const PageRequest(limit: 10),
            context: testContext(),
          )
          .toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineSuccess<QueryBatch>>());
      expect((results.single as EngineSuccess<QueryBatch>).value.rows, hasLength(1));
    });

    test('caps total rows across streamed preview batches', () async {
      final batch = QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(
            id: 'column-1',
            name: 'OrderId',
            logicalType: 'integer',
            nullable: false,
          ),
        ],
        rows: const <List<TypedValue>>[<TypedValue>[IntegerValue(42)]],
        partial: true,
      );
      final item = EngineResult<QueryBatch>.success(batch);
      final service = _service(
        TestDiscovery(Stream.fromIterable(<EngineResult<QueryBatch>>[item, item])),
      );

      final results = await service
          .preview(
            profileId: 'profile-1',
            generation: testGeneration,
            session: const SessionRef('session-1'),
            databaseId: 'database-1',
            tableId: 'table-1',
            projection: _projection,
            page: const PageRequest(limit: 1),
            context: testContext(),
          )
          .toList();

      expect(results, hasLength(2));
      expect(results.first, isA<EngineSuccess<QueryBatch>>());
      expect(results.last, isA<EngineFailed<QueryBatch>>());
    });

    test('cancels the provider stream without delivering a batch', () async {
      var cancelled = false;
      final controller = StreamController<EngineResult<QueryBatch>>(
        onCancel: () => cancelled = true,
      );
      final token = CancellationToken();
      final service = _service(TestDiscovery(controller.stream));
      final delivered = <EngineResult<QueryBatch>>[];
      final subscription = service
          .preview(
            profileId: 'profile-1',
            generation: testGeneration,
            session: const SessionRef('session-1'),
            databaseId: 'database-1',
            tableId: 'table-1',
            projection: _projection,
            page: const PageRequest(limit: 10),
            context: testContext(cancellation: token),
          )
          .listen(delivered.add);
      await Future<void>.delayed(Duration.zero);
      token.cancel();
      await subscription.asFuture<void>();

      expect(cancelled, isTrue);
      expect(delivered.whereType<EngineSuccess<QueryBatch>>(), isEmpty);
      await controller.close();
    });
  });
}

CatalogPreviewService _service(TestDiscovery discovery) =>
    buildPreviewService(
      connector: TestConnector(),
      permissions: TestPermissions(granted: true),
      discovery: discovery,
    );

final _projection = Projection(
  schemaVersion: 1,
  columns: const <ColumnId>['column-1'],
  schemaFingerprint: 'sha256:one',
);
