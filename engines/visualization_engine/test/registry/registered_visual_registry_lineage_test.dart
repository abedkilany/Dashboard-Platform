import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/registry/registered_visual_registry.dart';
import 'package:test/test.dart';

import 'registered_visual_registry_test_support.dart' as testSupport;

void main() {
  late VisualSpec spec;
  late OperationContext context;
  late QueryResultRef resultRef;
  late testSupport.FakeVisualRegistryResultsPort results;
  late RegisteredVisualRegistry registry;

  setUp(() {
    spec = testSupport.visualRegistryTableSpec();
    context = OperationContext(
      correlationId: 'request-1',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(seconds: 15)),
      projectId: 'project-1',
      principalId: 'principal-1',
      sourceScope: const <String>['source-1'],
      modelRevision: 4,
    );
    resultRef = QueryResultRef('0123456789abcdef0123456789abcdef');
    results = testSupport.FakeVisualRegistryResultsPort(
      <String, ResultPageLease>{},
    );
    registry = RegisteredVisualRegistry(
      resultsPort: results,
      currentSpecResolver: (id, _) async => id == spec.id ? spec : null,
    );
  });

  tearDown(() => results.close());

  test(
    'checks ancestor authority before publication and before rendering',
    () async {
      final parent = QueryResultRef('parent-result-reference-00000007');
      final parentPage = testSupport.visualRegistryLease(parent);
      results.pages[resultRef.value] = testSupport.visualRegistryLease(
        resultRef,
        parents: [parent],
        omitQueryPlanIdentity: true,
        transformPlanIdentity: testSupport.createTransformIdentity(),
      );
      var allowed = true;
      registry = RegisteredVisualRegistry(
        resultsPort: results,
        currentSpecResolver: (id, _) async => id == spec.id ? spec : null,
        resolveAncestor: (ref, _) async {
          expect(ref.value, parent.value);
          return allowed
              ? EngineResult<ResultPageLease>.success(parentPage)
              : const EngineResult<ResultPageLease>.failure(
                  EngineFailure(code: 'revoked', message: 'Parent is revoked.'),
                );
        },
      );
      final registered = await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      );
      final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;
      allowed = false;
      expect(
        await registry.resolveCurrentVisual(ref, context),
        isA<EngineFailed<RegisteredVisualLease>>(),
      );
    },
  );

  test(
    'registers derived results through their current transform lineage',
    () async {
      final parent = QueryResultRef('parent-result-reference-00000001');
      results.pages[parent.value] = testSupport.visualRegistryLease(parent);
      results.pages[resultRef.value] = testSupport.visualRegistryLease(
        resultRef,
        parents: <QueryResultRef>[parent],
        omitQueryPlanIdentity: true,
        transformPlanIdentity: testSupport.createTransformIdentity(),
      );

      final registered = await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      );

      expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
      expect(results.resolveCalls, 2);
      final visual = (registered as EngineSuccess<RegisteredVisualRef>).value;
      final lease = await registry.resolveCurrentVisual(visual, context);
      expect(lease, isA<EngineSuccess<RegisteredVisualLease>>());
      expect(
        (lease as EngineSuccess<RegisteredVisualLease>).value.results,
        <QueryResultRef>[resultRef],
      );
    },
  );

  test(
    'binds derived continuation pages to one transform and parent chain',
    () async {
      final parent = QueryResultRef('parent-result-reference-00000006');
      final nextRef = QueryResultRef('derived-result-page-000000000000002');
      final transform = testSupport.createTransformIdentity();
      results.pages[parent.value] = testSupport.visualRegistryLease(parent);
      results.pages[resultRef.value] = testSupport.visualRegistryLease(
        resultRef,
        batch: QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('North')],
          ],
          continuation: 'derived-next-page-cursor-0001',
          partial: true,
        ),
        parents: <QueryResultRef>[parent],
        omitQueryPlanIdentity: true,
        transformPlanIdentity: transform,
        executionId: 'derived-execution-00000001',
      );
      results.pages[nextRef.value] = testSupport.visualRegistryLease(
        nextRef,
        batch: QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('South')],
          ],
          partial: false,
        ),
        parents: <QueryResultRef>[parent],
        omitQueryPlanIdentity: true,
        transformPlanIdentity: transform,
        executionId: 'derived-execution-00000001',
        pageOrdinal: 1,
        requestedCursor: 'derived-next-page-cursor-0001',
      );

      final registered = await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.fromIterable(<QueryResultRef>[
          resultRef,
          nextRef,
        ]),
        context,
      );

      expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
      final visual = (registered as EngineSuccess<RegisteredVisualRef>).value;
      final resolved = await registry.resolveCurrentVisual(visual, context);
      final lease = (resolved as EngineSuccess<RegisteredVisualLease>).value;
      expect(lease.data.fields['sourcePageCount'], 2);
      expect(lease.data.fields['state'], 'ready');

      await registry.releaseVisual(visual, context);
      results.pages[nextRef.value] = testSupport.visualRegistryLease(
        nextRef,
        batch: QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[TextValue('South')],
          ],
          partial: false,
        ),
        parents: <QueryResultRef>[parent],
        omitQueryPlanIdentity: true,
        transformPlanIdentity: TransformPlanIdentity(
          pipelineId: 'pipeline-visual-fixture-001',
          revision: 3,
          schemaVersion: 2,
        ),
        executionId: 'derived-execution-00000001',
        pageOrdinal: 1,
        requestedCursor: 'derived-next-page-cursor-0001',
      );
      expect(
        await registry.prepareRegistered(
          spec,
          Stream<QueryResultRef>.fromIterable(<QueryResultRef>[
            resultRef,
            nextRef,
          ]),
          context,
        ),
        isA<EngineFailed<RegisteredVisualRef>>(),
      );
    },
  );

  test(
    'derived parent revocation hides the visual and releases ownership',
    () async {
      final parent = QueryResultRef('parent-result-reference-00000002');
      results.pages[parent.value] = testSupport.visualRegistryLease(parent);
      results.pages[resultRef.value] = testSupport.visualRegistryLease(
        resultRef,
        parents: <QueryResultRef>[parent],
        omitQueryPlanIdentity: true,
        transformPlanIdentity: testSupport.createTransformIdentity(),
      );
      final registered = await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      );
      final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;

      results.revoke(parent);

      expect(
        await registry.resolveCurrentVisual(ref, context),
        isA<EngineFailed<RegisteredVisualLease>>(),
      );
      expect(results.releasedOwnershipCount, 1);
    },
  );

  test('rejects missing, ambiguous, or incomplete result identities', () async {
    results.pages[resultRef.value] = testSupport.visualRegistryLease(
      resultRef,
      omitQueryPlanIdentity: true,
    );
    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );

    final parent = QueryResultRef('parent-result-reference-00000003');
    results.pages[parent.value] = testSupport.visualRegistryLease(parent);
    results.pages[resultRef.value] = testSupport.visualRegistryLease(
      resultRef,
      parents: <QueryResultRef>[parent],
      transformPlanIdentity: testSupport.createTransformIdentity(),
    );
    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );

    results.pages[resultRef.value] = testSupport.visualRegistryLease(
      resultRef,
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
    );
    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );
  });

  test('rejects cyclic derived-result parent references', () async {
    final parent = QueryResultRef('parent-result-reference-00000004');
    final transform = testSupport.createTransformIdentity();
    results.pages[resultRef.value] = testSupport.visualRegistryLease(
      resultRef,
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: transform,
    );
    results.pages[parent.value] = testSupport.visualRegistryLease(
      parent,
      parents: <QueryResultRef>[resultRef],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: transform,
    );

    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );
  });

  test('rejects a parent result owned by another principal', () async {
    final parent = QueryResultRef('parent-result-reference-00000005');
    results.pages[parent.value] = testSupport.visualRegistryLease(
      parent,
      principalId: 'principal-2',
    );
    results.pages[resultRef.value] = testSupport.visualRegistryLease(
      resultRef,
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: testSupport.createTransformIdentity(),
    );

    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );
  });
}
