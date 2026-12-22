import 'package:dashboard_query_engine/src/provider_query_wire_values.dart';
import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/current_query_authority_resolver.dart';
import 'package:dashboard_query_engine/src/provider_execute_frame_binder.dart';
import 'package:dashboard_query_engine/src/registered_query_execution_checks.dart';
import 'package:dashboard_query_engine/src/trusted_query_plan_registry.dart';
import 'package:test/test.dart';

void main() {
  test('retains grouped sentinel in registry but not provider AST', () {
    final ast = <String, Object?>{
      'op': 'aggregate',
      'input': <String, Object?>{'op': 'scan', 'tableId': 'table-1'},
      'groups': <String>['column-1'],
      'measures': <Object?>[],
      'maxGroups': 10,
    };
    final encoded = encodeProviderAst(ast, maxGroups: 10);
    expect(encoded.containsKey('maxGroups'), isFalse);
    expect(ast['maxGroups'], 10);
    expect(encoded['groups'], ast['groups']);
    expect(() => encodeProviderAst(ast, maxGroups: 11), throwsFormatException);
    expect(() => encodeProviderAst(ast, maxGroups: null), throwsFormatException);
  });

  test('builds bounded immutable single-table Execute V2 frame', () async {
    final f = _Fixture();
    final binder = f.binder();
    final result = await binder.resolveFrame(
      f.session,
      f.authorized,
      const PageRequest(limit: 25),
      f.context,
    );
    expect(result, isA<EngineSuccess<ContractPayload>>());
    final frame = (result as EngineSuccess<ContractPayload>).value.fields;
    expect(frame['requestId'], f.context.requestId);
    expect(frame['operation'], 'execute');
    expect(frame, isNot(contains('sessionId')));
    final payload = frame['payload']! as Map<String, Object?>;
    expect(payload['planId'], f.planIdentity);
    expect(payload['modelRevision'], 8);
    expect(payload['ast'], <String, Object?>{
      'schemaVersion': 2,
      'fields': <String, Object?>{'op': 'scan', 'tableId': 'table-1'},
    });
    expect(payload['parameters'], isEmpty);
    expect(payload['projection'], <String>['column-1']);
    expect(payload['limit'], 25);
    expect(payload['page'], <String, Object?>{'limit': 25, 'cursor': null});
    expect(payload['grantScopes'], <Map<String, Object?>>[
      <String, Object?>{
        'resource': <String, Object?>{'kind': 'table', 'id': 'table-1'},
        'operations': <String>['query.read'],
        'policyRevision': 2,
        'grantRevision': 3,
      },
    ]);
    expect(
      () => (frame['payload']! as Map)['planId'] = 'changed',
      throwsUnsupportedError,
    );
    final repeated = await f.binder().resolveFrame(
      f.session,
      f.authorized,
      const PageRequest(limit: 25),
      f.context,
    );
    expect(repeated, isA<EngineSuccess<ContractPayload>>());
    expect(
      jsonEncode((repeated as EngineSuccess<ContractPayload>).value.fields),
      jsonEncode(frame),
    );
    expect(
      const RegisteredQueryExecutionChecks().validFrame(
        repeated.value,
        f.context,
        f.binding,
        f.authorized,
        1024 * 1024,
      ),
      isTrue,
    );
  });

  test(
    'rejects composite input and caller cursors before provider frame',
    () async {
      final f = _Fixture();
      final composite = _Fixture(
        sourceScope: const <String>['source-1', 'source-2'],
      );
      final result = await composite.binder().resolveFrame(
        composite.session,
        composite.authorized,
        const PageRequest(limit: 25),
        composite.context,
      );
      expect(result, isA<EngineFailed<ContractPayload>>());

      final cursor = await f.binder().resolveFrame(
        f.session,
        f.authorized,
        const PageRequest(limit: 25, cursor: 'caller-cursor'),
        f.context,
      );
      expect(cursor, isA<EngineFailed<ContractPayload>>());
    },
  );
}

final class _Fixture {
  _Fixture({List<String> sourceScope = const <String>['source-1']})
    : context = OperationContext(
        correlationId: 'request-child-1',
        requestId: 'child-request-1',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(seconds: 5)),
        projectId: 'project-1',
        principalId: 'principal-1',
        roleId: 'role-1',
        sourceScope: sourceScope,
        modelRevision: 8,
        budget: const ExecutionBudget(
          maxRows: 50,
          maxBytes: 512 * 1024,
          timeout: Duration(seconds: 5),
          maxConcurrency: 1,
        ),
      );

  final session = const SessionRef('session-1');
  final generation = const SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-1',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: 'source-1',
  );
  final OperationContext context;
  final String authorizationRef = List<String>.filled(43, 'A').join();
  final String planIdentity = List<String>.filled(43, 'B').join();
  final String databaseId = 'database-1';
  final String tableId = 'table-1';
  final SchemaSnapshot schema = SchemaSnapshot(
    schemaVersion: 2,
    sourceId: 'source-1',
    databaseId: 'database-1',
    tables: <SchemaTable>[
      SchemaTable(
        id: 'table-1',
        physicalName: 'Orders',
        objectKind: SchemaObjectKind.table,
        columns: const <SchemaColumn>[
          SchemaColumn(
            id: 'column-1',
            physicalName: 'Id',
            logicalType: 'integer',
            nullable: false,
          ),
        ],
      ),
    ],
    columns: const <SchemaColumn>[],
    keys: const <SchemaKey>[],
    revision: 4,
    fingerprint: 'schema-fingerprint-4',
    visibility: SchemaVisibility.authorizedSubset,
  );
  late final PermissionGrantSnapshot queryGrant = PermissionGrantSnapshot(
    ref: PermissionGrantRef('grant-reference-query-0001'),
    session: session,
    generation: generation,
    principalId: 'principal-1',
    roleId: 'role-1',
    scope: RequiredScope(
      schemaVersion: 1,
      resource: const SecurityResource(kind: 'table', id: 'table-1'),
      operations: const <String>['query.read'],
    ),
    policyRevision: 2,
    grantRevision: 3,
    checkedAt: DateTime.now().toUtc(),
    expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 15)),
  );
  late final CurrentQueryAuthority authority = CurrentQueryAuthority(
    session: session,
    generation: generation,
    schema: schema,
    grants: <PermissionGrantSnapshot>[
      _grant('source', 'source-1', 'catalog.read', 0),
      _grant('database', databaseId, 'catalog.read', 1),
      queryGrant,
    ],
    privacy: SourcePrivacyStamp(
      generation: generation,
      label: SourcePrivacyLabel.internal,
      policyRevision: 1,
      labelRevision: 1,
      purposeId: 'query',
      audienceId: 'analyst',
      evidenceId: 'privacy-evidence-1',
    ),
  );
  late final QueryPlan plan = QueryPlan(
    sourceScopes: const <String>['source-1'],
    ast: RelationalQueryAst(
      schemaVersion: 2,
      fields: const <String, Object?>{'op': 'scan', 'tableId': 'table-1'},
    ),
    parameterValues: const <QueryParameter>[],
    projection: const <String>['column-1'],
    filters: const <QueryPredicate>[],
    aggregates: const <QueryAggregate>[],
    order: const <QuerySort>[],
    limit: 25,
    securityScope: const SecurityScope(
      principalId: 'principal-1',
      roleId: 'role-1',
    ),
    revision: 8,
  );
  late final RegisteredQueryPlanBinding binding = RegisteredQueryPlanBinding(
    plan: plan,
    session: session,
    generation: generation,
    databaseId: databaseId,
    tableIds: <String>[tableId],
    page: const PageRequest(limit: 25),
    authority: authority,
    planIdentity: planIdentity,
  );
  late final AuthorizedPlan authorized = AuthorizedPlan(
    schemaVersion: 2,
    fields: <String, Object?>{'authorizationRef': authorizationRef},
  );

  PermissionGrantSnapshot _grant(
    String kind,
    String id,
    String operation,
    int index,
  ) {
    final checkedAt = DateTime.now().toUtc();
    return PermissionGrantSnapshot(
      ref: PermissionGrantRef('grant-reference-$kind-000$index'),
      session: session,
      generation: generation,
      principalId: 'principal-1',
      roleId: 'role-1',
      scope: RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(kind: kind, id: id),
        operations: <String>[operation],
      ),
      policyRevision: 1,
      grantRevision: 1,
      checkedAt: checkedAt,
      expiresAt: checkedAt.add(const Duration(seconds: 15)),
    );
  }

  ProviderExecuteFrameBinder binder() => ProviderExecuteFrameBinder(
    resolveBinding: (authorized, context) async =>
        EngineResult.success(binding),
  );
}
