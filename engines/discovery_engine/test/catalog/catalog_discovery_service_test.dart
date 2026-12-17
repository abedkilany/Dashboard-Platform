import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import 'catalog_test_support.dart';

void main() {
  group('CatalogDiscoveryService', () {
    test('does not call a provider when permission evidence is missing', () async {
      final connector = TestConnector();
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 0);
    });

    test('lists a bounded source-scoped page after current profile and grants',
        () async {
      final connector = TestConnector();
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineSuccess<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 1);
      expect(
        (result as EngineSuccess<Page<CatalogDatabase>>).value.items,
        hasLength(1),
      );
    });

    test('blocks catalog handoff when permission revision changes during I/O',
        () async {
      final connector = TestConnector();
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true, changingRevision: true),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 1);
    });

    test('rejects unknown profile generation before provider access', () async {
      final connector = TestConnector();
      final service = buildDiscoveryService(
        connector: connector,
        profiles: const TestProfiles(current: false),
        permissions: TestPermissions(granted: true),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 0);
    });
  });
}
