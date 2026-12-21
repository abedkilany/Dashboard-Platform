import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../../lib/src/permission_policy_repository.dart';
import '../../lib/src/permission_port_adapter.dart';
import 'permission_storage_test_support.dart';

final class PermissionAdapterHarness {
  PermissionAdapterHarness._({
    required this.profiles,
    required this.connector,
    required this.invalidator,
    required this.adapter,
  });

  final PermissionTestProfiles profiles;
  final PermissionTestConnector connector;
  final PermissionTestInvalidator invalidator;
  final PermissionPortAdapter adapter;

  static Future<PermissionAdapterHarness> create({
    required RequiredScope scope,
    bool savePolicy = true,
  }) async {
    final profiles = PermissionTestProfiles()
      ..items['profile-1'] = permissionTestProfile();
    final connector = PermissionTestConnector();
    final invalidator = PermissionTestInvalidator();
    final repository = PermissionPolicyRepository(
      PermissionTestStorage(document: permissionTestProject()),
      profiles,
    );
    if (savePolicy) {
      await repository.write(
        profileId: 'profile-1',
        generation: permissionTestGeneration(),
        scope: scope,
        expectedPolicyRevision: null,
        context: permissionTestContext(),
      );
    }
    return PermissionAdapterHarness._(
      profiles: profiles,
      connector: connector,
      invalidator: invalidator,
      adapter: PermissionPortAdapter(
        connector: connector,
        profiles: profiles,
        policies: repository,
        generationForSession: (session, context) async =>
            permissionTestGeneration(),
        invalidator: invalidator,
        clock: () => DateTime.utc(2026, 1, 2),
      ),
    );
  }
}

ObservedGrants permissionTestGrants(PermissionState state) => ObservedGrants(
  schemaVersion: 1,
  resource: const SecurityResource(kind: 'source', id: 'source-1'),
  operations: <PermissionItem>[
    PermissionItem(operation: 'catalog.read', state: state),
  ],
  evidence: <PermissionEvidence>[
    PermissionEvidence(
      kind: 'provider-metadata',
      reference: 'permission-snapshot-1',
      observedAt: DateTime.utc(2026, 1, 1),
    ),
  ],
);

final class PermissionTestConnector implements ConnectorPort {
  ObservedGrants? observed;
  void Function()? afterGrant;
  Future<void> Function()? beforeGrant;
  int grantCalls = 0;

  @override
  Future<EngineResult<ObservedGrants>> grants(
    SessionRef session,
    SecurityResource scope,
    OperationContext context,
  ) async {
    grantCalls++;
    final result = observed!;
    await beforeGrant?.call();
    afterGrant?.call();
    return EngineResult<ObservedGrants>.success(result);
  }

  @override
  Future<EngineResult<SessionRef>> connect(
    ConnectionProfile profile,
    SecretMaterial? secret,
    OperationContext context,
  ) async => throw UnimplementedError();

  @override
  Future<EngineResult<Page<CatalogDatabase>>> listDatabases(
    SessionRef session,
    PageRequest page,
    OperationContext context,
  ) async => throw UnimplementedError();

  @override
  Future<EngineResult<SchemaSnapshot>> schema(
    SessionRef session,
    DatabaseId database,
    PageRequest page,
    OperationContext context,
  ) async => throw UnimplementedError();

  @override
  Stream<EngineResult<QueryBatch>> execute(
    SessionRef session,
    AuthorizedPlan plan,
    OperationContext context,
  ) => throw UnimplementedError();

  @override
  Future<EngineResult<void>> cancel(
    SessionRef session,
    RequestId requestId,
    OperationContext context,
  ) async => throw UnimplementedError();

  @override
  Future<EngineResult<void>> close(
    SessionRef session,
    OperationContext context,
  ) async => throw UnimplementedError();
}

final class PermissionTestInvalidator implements PermissionStateInvalidator {
  final List<({int previousRevision, int currentRevision})> calls = [];
  bool failNext = false;

  @override
  Future<void> invalidate({
    required SessionRef session,
    required SecurityResource resource,
    required SourceGenerationStamp previousGeneration,
    required SourceGenerationStamp currentGeneration,
    required int previousRevision,
    required int currentRevision,
    required OperationContext context,
  }) async {
    calls.add((
      previousRevision: previousRevision,
      currentRevision: currentRevision,
    ));
    if (failNext) {
      failNext = false;
      throw StateError('invalidation unavailable');
    }
  }
}
