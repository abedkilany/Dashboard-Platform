import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/catalog/catalog_preview_service.dart';
import 'catalog_test_support.dart';

void main() {
  group('CatalogPreviewService', () {
    test('rejects a page above the bounded preview row limit', () async {
      final service = _service();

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
      expect(
        (results.single as EngineFailed<QueryBatch>).failure.code,
        'preview.request.invalid',
      );
    });

    test('does not expose a raw preview stream without D03 result authority',
        () async {
      final service = _service();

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
      expect(results.single, isA<EngineFailed<QueryBatch>>());
      expect(
        (results.single as EngineFailed<QueryBatch>).failure.code,
        'preview.authority.unavailable',
      );
    });

    test('blocks otherwise shaped batches until D03 resolves a registered ref',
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
      expect(batch.rows, hasLength(1));
      final service = _service();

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

      expect(results.single, isA<EngineFailed<QueryBatch>>());
    });

    test('does not hand off any batch after caller cancellation', () async {
      final token = CancellationToken();
      token.cancel();
      final results = await _service()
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
          .toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryBatch>>());
      expect(
        (results.single as EngineFailed<QueryBatch>).failure.code,
        'operation.cancelled',
      );
    });
  });
}

CatalogPreviewService _service() =>
    buildPreviewService(permissions: TestPermissions(granted: true));

final _projection = Projection(
  schemaVersion: 2,
  columns: const <ColumnId>['column-1'],
  schemaFingerprint: 'sha256:one',
);
