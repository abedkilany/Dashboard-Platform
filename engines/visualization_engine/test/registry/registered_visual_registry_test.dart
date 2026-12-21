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
  late Map<String, VisualSpec> currentSpecs;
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
    currentSpecs = <String, VisualSpec>{spec.id: spec};
    registry = RegisteredVisualRegistry(
      resultsPort: results,
      currentSpecResolver: (id, _) async => currentSpecs[id],
    );
  });

  tearDown(() => results.close());

  test('rejects forged references and a stale visual revision', () async {
    final forged = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    expect(forged, isA<EngineFailed<RegisteredVisualRef>>());

    final next = testSupport.visualRegistryTableSpec(revision: 2);
    currentSpecs[next.id] = next;
    final stale = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    expect(stale, isA<EngineFailed<RegisteredVisualRef>>());
    expect(results.resolveCalls, 0);
  });

  test(
    'table registration preserves only the safe masked issue record',
    () async {
      results.pages[resultRef.value] = testSupport.visualRegistryLease(
        resultRef,
        batch: QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[NullValue()],
          ],
          partial: false,
        ),
        issues: const <ResultCellIssue>[
          ResultCellIssue(
            rowIndex: 0,
            columnId: 'label',
            code: 'conversion.invalid',
          ),
        ],
      );

      final registered = await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      );
      expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
      final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;
      final resolved = await registry.resolveCurrentVisual(ref, context);
      expect(resolved, isA<EngineSuccess<RegisteredVisualLease>>());
      final data =
          (resolved as EngineSuccess<RegisteredVisualLease>).value.data;
      expect(data.fields['kind'], 'table');
      expect(data.fields['issues'], hasLength(1));
      final issue = (data.fields['issues']! as List).single as Map;
      expect(issue['code'], 'conversion.invalid');
      expect(issue.containsKey('providerMessage'), isFalse);
    },
  );

  test(
    'immediately invalidates visuals on an input result revocation',
    () async {
      results.pages[resultRef.value] = testSupport.visualRegistryLease(
        resultRef,
      );
      final registered = await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      );
      final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;
      results.revoke(resultRef);
      final resolved = await registry.resolveCurrentVisual(ref, context);
      expect(resolved, isA<EngineFailed<RegisteredVisualLease>>());
      expect(results.releasedOwnershipCount, 1);
    },
  );

  test('releasing a visual releases its consumer ownership only', () async {
    results.pages[resultRef.value] = testSupport.visualRegistryLease(resultRef);
    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;

    final released = await registry.releaseVisual(ref, context);

    expect(released, isA<EngineSuccess<void>>());
    expect(results.releasedOwnershipCount, 1);
    expect(results.revoked, isEmpty);
  });

  test('table projection binds and combines the full page chain', () async {
    final nextRef = QueryResultRef('result-page-2-opaque-reference-001');
    results.pages[resultRef.value] = testSupport.visualRegistryLease(
      resultRef,
      batch: QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('North')],
        ],
        continuation: 'opaque-next-page-cursor-001',
        partial: true,
      ),
      executionId: 'execution-identity-00000001',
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
      executionId: 'execution-identity-00000001',
      pageOrdinal: 1,
      requestedCursor: 'opaque-next-page-cursor-001',
    );

    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.fromIterable(<QueryResultRef>[resultRef, nextRef]),
      context,
    );

    expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
    final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;
    final visual = await registry.resolveCurrentVisual(ref, context);
    final lease = (visual as EngineSuccess<RegisteredVisualLease>).value;
    expect(lease.results, <QueryResultRef>[resultRef, nextRef]);
    expect(lease.data.fields['sourcePageCount'], 2);
    expect(lease.data.fields['state'], 'ready');
    await registry.releaseVisual(ref, context);
    expect(results.releasedOwnershipCount, 2);
  });

  test('registers table, matrix, and chart projectors by default', () {
    expect(
      RegisteredVisualRegistry.defaultPageProjectors.keys.toSet(),
      <String>{'table', 'matrix'},
    );
    expect(
      RegisteredVisualRegistry.defaultProjectors.keys.toSet(),
      containsAll(<String>{'column', 'line', 'combo', 'map'}),
    );
  });

  test('registers a current authorized declarative visual', () async {
    final custom = _customVisualSpec(<String, Object?>{
      'schemaVersion': 1,
      'profile': 'basic_marks_v1',
      'accessibilityLabel': 'Bound value mark',
      'encodings': <String, Object?>{},
      'marks': <Map<String, Object?>>[
        <String, Object?>{
          'shape': 'rect',
          'x': 0.5,
          'y': 0.5,
          'width': 0.25,
          'height': 0.25,
          'fill': 'theme:primary',
        },
      ],
    });
    currentSpecs[custom.id] = custom;
    results.pages[resultRef.value] = testSupport.visualRegistryLease(resultRef);

    final registered = await registry.prepareRegistered(
      custom,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
    final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;
    final resolved = await registry.resolveCurrentVisual(ref, context);
    expect(resolved, isA<EngineSuccess<RegisteredVisualLease>>());
    final lease = (resolved as EngineSuccess<RegisteredVisualLease>).value;
    expect(lease.visualId, custom.id);
    expect(lease.visualRevision, custom.revision);
    expect(lease.data.fields['kind'], 'custom_declarative');
    expect(lease.data.fields['state'], 'ready');
    expect(
      lease.data.fields['customVisual'],
      custom.style.fields['customVisual'],
    );
    await registry.releaseVisual(ref, context);
  });

  test('rejects executable or external declarative visual content', () async {
    for (final (id, forbidden) in <(String, Map<String, Object?>)>[
      (
        'custom-code',
        <String, Object?>{
          'shape': 'circle',
          'x': 0.5,
          'y': 0.5,
          'radius': 0.1,
          'code': 'return fetch("https://example.invalid")',
        },
      ),
      (
        'custom-external',
        <String, Object?>{
          'shape': 'circle',
          'x': 0.5,
          'y': 0.5,
          'radius': 0.1,
          'url': 'https://example.invalid/visual.js',
        },
      ),
    ]) {
      final custom = _customVisualSpec(<String, Object?>{
        'schemaVersion': 1,
        'profile': 'basic_marks_v1',
        'accessibilityLabel': 'Rejected unsafe mark',
        'encodings': <String, Object?>{},
        'marks': <Map<String, Object?>>[forbidden],
      }, id: id);
      currentSpecs[custom.id] = custom;
      results.pages[resultRef.value] = testSupport.visualRegistryLease(
        resultRef,
      );
      final result = await registry.prepareRegistered(
        custom,
        Stream<QueryResultRef>.value(resultRef),
        context,
      );
      expect(result, isA<EngineFailed<RegisteredVisualRef>>(), reason: id);
    }
  });
}

VisualSpec _customVisualSpec(
  Map<String, Object?> customVisual, {
  String id = 'visual-custom',
}) => VisualSpec(
  id: id,
  type: 'custom_declarative',
  bindings: const <VisualBinding>[],
  format: FormatSpec(schemaVersion: 1, fields: <String, Object?>{}),
  style: VisualStyle(
    schemaVersion: 1,
    fields: <String, Object?>{'customVisual': customVisual},
  ),
  interaction: VisualInteraction(
    schemaVersion: 1,
    fields: <String, Object?>{'selectionEnabled': false},
  ),
  revision: 1,
);
