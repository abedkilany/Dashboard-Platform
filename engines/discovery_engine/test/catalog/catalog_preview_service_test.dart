import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/catalog/catalog_preview_service.dart';
import 'catalog_test_support.dart';

void main() {
  group('CatalogPreviewService', () {
    test('rejects a page above the bounded preview row limit', () async {
      final service = _service();

      final results = await service
          .previewAuthorized(
            profileId: 'profile-1',
            generation: testGeneration,
            session: const SessionRef('session-1'),
            databaseId: 'database-1',
            tableId: 'table-1',
            projection: _projection,
            page: const PageRequest(limit: 1001),
            context: testContext(),
          )
          .toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryResultRef>>());
      expect(
        (results.single as EngineFailed<QueryResultRef>).failure.code,
        'preview.request.invalid',
      );
    });

    test(
      'fails closed when the D03 authorize function is not injected',
      () async {
        final results = await _service()
            .previewAuthorized(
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

        expect(results.single, isA<EngineFailed<QueryResultRef>>());
        expect(
          (results.single as EngineFailed<QueryResultRef>).failure.code,
          'preview.authority.unavailable',
        );
      },
    );

    test(
      'uses the injected registered plan and returns its validated ref',
      () async {
        final resultsPort = TestAuthorizedQueryResults(_lease());
        PageRequest? authorizedPage;
        Projection? authorizedProjection;
        final authorize = _authorize((page, projection) {
          authorizedPage = page;
          authorizedProjection = projection;
        });
        final service = _authorizedService(resultsPort, authorize);

        final refs = await service
            .previewAuthorized(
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

        expect(refs, hasLength(1));
        expect(refs.single, isA<EngineSuccess<QueryResultRef>>());
        expect(authorizedPage?.limit, 10);
        expect(authorizedProjection?.columns, <ColumnId>['column-1']);
      },
    );

    test(
      'forwards one opaque continuation into the next authorized page',
      () async {
        const cursor = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
        PageRequest? authorizedPage;
        final resultsPort = TestAuthorizedQueryResults(
          _lease(
            requestedCursor: cursor,
            executionId: 'preview-execution-0001',
            pageOrdinal: 1,
          ),
        );
        final service = _authorizedService(
          resultsPort,
          _authorize((page, _) => authorizedPage = page),
        );

        final refs = await service
            .previewAuthorized(
              profileId: 'profile-1',
              generation: testGeneration,
              session: const SessionRef('session-1'),
              databaseId: 'database-1',
              tableId: 'table-1',
              projection: _projection,
              page: const PageRequest(limit: 10, cursor: cursor),
              context: testContext(),
            )
            .toList();

        expect(refs.single, isA<EngineSuccess<QueryResultRef>>());
        expect(authorizedPage?.cursor, cursor);
        expect(resultsPort.releases, 0);
      },
    );

    test(
      'rejects a malformed oversized app cursor before authorization',
      () async {
        var planCalls = 0;
        final service = _authorizedService(
          TestAuthorizedQueryResults(_lease()),
          _authorize((_, __) {
            planCalls++;
          }),
        );
        final refs = await service
            .previewAuthorized(
              profileId: 'profile-1',
              generation: testGeneration,
              session: const SessionRef('session-1'),
              databaseId: 'database-1',
              tableId: 'table-1',
              projection: _projection,
              page: PageRequest(
                limit: 10,
                cursor: List<String>.filled(2049, 'x').join(),
              ),
              context: testContext(),
            )
            .toList();

        expect(refs.single, isA<EngineFailed<QueryResultRef>>());
        expect(planCalls, 0);
      },
    );

    test('rechecks catalog grants before authorizing a preview plan', () async {
      final resultsPort = TestAuthorizedQueryResults(_lease());
      var planCalls = 0;
      final service = buildPreviewService(
        permissions: TestPermissions(granted: true, changingRevision: true),
        connector: TestConnector(),
        authorizeCatalogPreview:
            ({
              required session,
              required generation,
              required databaseId,
              required tableId,
              required projection,
              required page,
              required context,
            }) async {
              planCalls++;
              return EngineResult<AuthorizedPlan>.success(
                AuthorizedPlan(
                  schemaVersion: 2,
                  fields: const <String, Object?>{
                    'authorizationRef': 'plan-ref',
                  },
                ),
              );
            },
        queryResults: resultsPort,
      );

      final results = await service
          .previewAuthorized(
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

      expect(results.single, isA<EngineFailed<QueryResultRef>>());
      expect(planCalls, 0);
      expect(resultsPort.releases, 0);
    });

    test(
      'resolves and releases a registered preview at the render boundary',
      () async {
        final resultsPort = TestAuthorizedQueryResults(_lease());
        final service = _authorizedService(resultsPort, _authorize());
        final context = testContext();

        final resolved = await service.resolvePreviewResult(
          ref: resultsPort.lease.ref,
          profileId: 'profile-1',
          generation: testGeneration,
          session: const SessionRef('session-1'),
          databaseId: 'database-1',
          tableId: 'table-1',
          projection: _projection,
          page: const PageRequest(limit: 10),
          context: context,
        );

        expect(resolved, isA<EngineSuccess<ResultPageLease>>());
        expect(
          (resolved as EngineSuccess<ResultPageLease>)
              .value
              .page
              .maskedBatchForErrorAwareProcessing
              .rows,
          hasLength(1),
        );
        await service.releasePreviewResult(resultsPort.lease.ref, context);
        expect(resultsPort.releases, 1);
      },
    );

    test(
      'rejects a result whose columns differ from the selected projection',
      () async {
        final resultsPort = TestAuthorizedQueryResults(
          _lease(columnId: 'other'),
        );
        final service = _authorizedService(resultsPort, _authorize());

        final refs = await service
            .previewAuthorized(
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

        expect(refs.single, isA<EngineFailed<QueryResultRef>>());
        expect(resultsPort.releases, 1);
      },
    );

    test('keeps raw preview fixture API fail-closed in production', () async {
      final results = await _service()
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
      expect(
        (results.single as EngineFailed<QueryBatch>).failure.code,
        'preview.authority.unavailable',
      );
    });

    test('does not produce a ref after caller cancellation', () async {
      final token = CancellationToken()..cancel();
      final results =
          await _authorizedService(
                TestAuthorizedQueryResults(_lease()),
                _authorize(),
              )
              .previewAuthorized(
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

      expect(results.single, isA<EngineFailed<QueryResultRef>>());
      expect(
        (results.single as EngineFailed<QueryResultRef>).failure.code,
        'operation.cancelled',
      );
    });
  });
}

CatalogPreviewService _service() =>
    buildPreviewService(permissions: TestPermissions(granted: true));

CatalogPreviewService _authorizedService(
  TestAuthorizedQueryResults results,
  AuthorizeCatalogPreview authorize,
) => buildPreviewService(
  permissions: TestPermissions(granted: true),
  connector: TestConnector(),
  queryResults: results,
  authorizeCatalogPreview: authorize,
);

AuthorizeCatalogPreview _authorize([
  void Function(PageRequest page, Projection projection)? onAuthorize,
]) =>
    ({
      required SessionRef session,
      required SourceGenerationStamp generation,
      required DatabaseId databaseId,
      required TableId tableId,
      required Projection projection,
      required PageRequest page,
      required OperationContext context,
    }) async {
      onAuthorize?.call(page, projection);
      return EngineResult<AuthorizedPlan>.success(
        AuthorizedPlan(
          schemaVersion: 2,
          fields: const <String, Object?>{
            'authorizationRef': 'registered-preview-plan-ref-0001',
          },
        ),
      );
    };

ResultPageLease _lease({
  String columnId = 'column-1',
  String? requestedCursor,
  String? executionId,
  int pageOrdinal = 0,
}) {
  final now = DateTime.now().toUtc();
  final ref = QueryResultRef('registered-preview-result-ref-0001');
  final privacy = SourcePrivacyStamp(
    generation: testGeneration,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'dashboard-preview',
    audienceId: 'project-users',
    evidenceId: 'fixture-policy-evidence',
  );
  return ResultPageLease(
    ref: ref,
    requestId: 'request-1',
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: null,
    modelRevision: 1,
    intent: ResultReadIntent.preview,
    schemas: <ResultSchemaProvenance>[
      ResultSchemaProvenance(
        session: const SessionRef('session-1'),
        generation: testGeneration,
        databaseId: 'database-1',
        schemaRevision: 1,
        schemaFingerprint: 'sha256:one',
        privacy: privacy,
        grants: <PermissionGrantRef>[
          PermissionGrantRef('fixture-preview-grant-reference-0001'),
        ],
      ),
    ],
    authorizedColumnIds: <ColumnId>{columnId},
    parentResults: const <QueryResultRef>[],
    queryPlanIdentity: QueryPlanIdentity(
      planId: 'registered_preview_plan_0001',
      revision: 1,
      schemaFingerprint: 'sha256:one',
    ),
    executionId: executionId,
    pageOrdinal: pageOrdinal,
    requestedCursor: requestedCursor,
    page: ErrorAwareResultPage(
      maskedBatch: QueryBatch(
        columns: <QueryColumn>[
          QueryColumn(
            id: columnId,
            name: 'OrderId',
            logicalType: 'integer',
            nullable: false,
          ),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(42)],
        ],
        partial: false,
      ),
      issues: const <ResultCellIssue>[],
    ),
    expiresAt: now.add(const Duration(seconds: 20)),
  );
}

final _projection = Projection(
  schemaVersion: 2,
  columns: const <ColumnId>['column-1'],
  schemaFingerprint: 'sha256:one',
);
