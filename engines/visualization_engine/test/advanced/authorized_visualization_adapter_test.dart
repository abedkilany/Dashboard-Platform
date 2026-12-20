import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/registry/authorized_visualization_adapter.dart';
import 'package:test/test.dart';

import 'advanced_visual_fixtures.dart';

void main() {
  late VisualSpec spec;
  late OperationContext context;
  late QueryResultRef ref;

  setUp(() {
    spec = visual(
      type: 'waterfall',
      bindings: const <VisualBinding>[
        VisualBinding(role: 'category', columnId: 'category'),
        VisualBinding(role: 'delta', columnId: 'delta'),
      ],
    );
    context = OperationContext(
      correlationId: 'request-1',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(seconds: 30)),
      projectId: 'project-1',
      principalId: 'principal-1',
      modelRevision: 1,
    );
    ref = QueryResultRef('0123456789abcdef');
  });

  test('rejects a forged result ref that D03 cannot resolve', () async {
    final authority = _FakeResultsPort(const <String, QueryResultLease>{});
    final adapter = AuthorizedVisualizationAdapter.withAdvancedVisuals(
      resultsPort: authority,
    );

    final result = await adapter.prepareAuthorized(
      spec,
      Stream<QueryResultRef>.value(ref),
      context,
    );

    expect(result, isA<EngineFailed<AuthorizedVisualData>>());
    expect(authority.resolveCalls, 1);
    expect(authority.revalidateCalls, 0);
  });

  test(
    'preserves partial state and withholds publication after revocation',
    () async {
      final lease = _lease(ref, partial: true, continuation: 'next-page');
      final authority = _FakeResultsPort(<String, QueryResultLease>{
        ref.value: lease,
      }, revokeOnRevalidation: true);
      final adapter = AuthorizedVisualizationAdapter.withAdvancedVisuals(
        resultsPort: authority,
      );

      final result = await adapter.prepareAuthorized(
        spec,
        Stream<QueryResultRef>.value(ref),
        context,
      );

      expect(result, isA<EngineFailed<AuthorizedVisualData>>());
      expect(authority.revalidateCalls, 1);
    },
  );

  test('rejects expired leases and unauthorized visual bindings', () async {
    final expired = _lease(ref, expiresAt: DateTime.now().toUtc());
    final expiredAuthority = _FakeResultsPort(<String, QueryResultLease>{
      ref.value: expired,
    });
    final adapter = AuthorizedVisualizationAdapter.withAdvancedVisuals(
      resultsPort: expiredAuthority,
    );
    final expiredResult = await adapter.prepareAuthorized(
      spec,
      Stream<QueryResultRef>.value(ref),
      context,
    );
    expect(expiredResult, isA<EngineFailed<AuthorizedVisualData>>());
    expect(expiredAuthority.revalidateCalls, 0);

    final restrictedRef = QueryResultRef('fedcba9876543210');
    final restrictedAuthority = _FakeResultsPort(<String, QueryResultLease>{
      restrictedRef.value: _lease(
        restrictedRef,
        authorizedColumnIds: const <String>{'category'},
      ),
    });
    final restrictedAdapter =
        AuthorizedVisualizationAdapter.withAdvancedVisuals(
          resultsPort: restrictedAuthority,
        );
    final restrictedResult = await restrictedAdapter.prepareAuthorized(
      spec,
      Stream<QueryResultRef>.value(restrictedRef),
      context,
    );
    expect(restrictedResult, isA<EngineFailed<AuthorizedVisualData>>());
    expect(restrictedAuthority.revalidateCalls, 0);
  });
}

QueryResultLease _lease(
  QueryResultRef ref, {
  bool partial = false,
  String? continuation,
  DateTime? expiresAt,
  Set<String> authorizedColumnIds = const <String>{'category', 'delta'},
}) {
  const generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-1',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: 'source-1',
  );
  final grant = PermissionGrantRef('0123456789abcdef');
  return QueryResultLease(
    ref: ref,
    requestId: 'request-1',
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: null,
    modelRevision: 1,
    sources: <QuerySourceProvenance>[
      QuerySourceProvenance(
        generation: generation,
        schemaRevision: 1,
        privacy: SourcePrivacyStamp(
          generation: generation,
          label: SourcePrivacyLabel.internal,
          policyRevision: 1,
          labelRevision: 1,
          purposeId: 'purpose-1',
          audienceId: 'audience-1',
          evidenceId: 'evidence-1',
        ),
        grants: <PermissionGrantRef>[grant],
      ),
    ],
    authorizedColumnIds: authorizedColumnIds,
    batch: QueryBatch(
      columns: <QueryColumn>[
        column('category', 'text'),
        column('delta', 'decimal'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('North'), DecimalValue('1.25')],
      ],
      partial: partial,
      continuation: continuation,
    ),
    measuredBytes: 64,
    expiresAt:
        expiresAt ?? DateTime.now().toUtc().add(const Duration(seconds: 5)),
  );
}

final class _FakeResultsPort implements AuthorizedQueryResultsPort {
  _FakeResultsPort(this.leases, {this.revokeOnRevalidation = false});

  final Map<String, QueryResultLease> leases;
  final bool revokeOnRevalidation;
  int resolveCalls = 0;
  int revalidateCalls = 0;

  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) => const Stream<EngineResult<QueryResultRef>>.empty();

  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    resolveCalls++;
    final lease = leases[ref.value];
    if (lease == null) {
      return const EngineResult<QueryResultLease>.failure(
        EngineFailure(code: 'unregistered', message: 'Unknown result ref.'),
      );
    }
    return EngineResult<QueryResultLease>.success(lease);
  }

  @override
  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    revalidateCalls++;
    if (revokeOnRevalidation) {
      return const EngineResult<void>.failure(
        EngineFailure(code: 'revoked', message: 'Result was revoked.'),
      );
    }
    return const EngineResult<void>.success(null);
  }

  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) =>
      const Stream<QueryResultRevocation>.empty();

  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => const EngineResult<void>.success(null);
}
