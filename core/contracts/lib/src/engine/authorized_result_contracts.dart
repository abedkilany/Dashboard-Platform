import '../operation/operation_context.dart';
import '../security/source_invalidation.dart';
import 'engine_contract.dart';
import 'engine_port_types.dart';
import 'read_authority_contracts.dart';

/// Process-local opaque result registry key. Not a capability by itself.
final class QueryResultRef {
  QueryResultRef(this.value) {
    validateAuthorityReference(value);
  }

  final String value;
}

/// Per-source lineage; each grant is independently rechecked by D02 authority.
final class QuerySourceProvenance {
  QuerySourceProvenance({
    required this.generation,
    required this.schemaRevision,
    required this.privacy,
    required List<PermissionGrantRef> grants,
  }) : grants = List<PermissionGrantRef>.unmodifiable(grants.take(257)) {
    validateResolvedGeneration(generation);
    if (schemaRevision < 1 ||
        privacy.generation != generation ||
        this.grants.isEmpty ||
        this.grants.length > 256 ||
        this.grants.map((grant) => grant.value).toSet().length !=
            this.grants.length) {
      throw ArgumentError('Incomplete query source provenance.');
    }
  }

  final SourceGenerationStamp generation;
  final int schemaRevision;
  final SourcePrivacyStamp privacy;
  final List<PermissionGrantRef> grants;
}

/// Shape returned by the injected D03 authority; not independently trusted
/// just because its public constructor succeeds. Never persist or log rows or
/// references; the registry revalidates each use. One bounded page only.
final class QueryResultLease {
  QueryResultLease({
    required this.ref,
    required this.requestId,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required List<QuerySourceProvenance> sources,
    required Set<ColumnId> authorizedColumnIds,
    required this.batch,
    required this.measuredBytes,
    required this.expiresAt,
  }) : sources = List<QuerySourceProvenance>.unmodifiable(sources.take(65)),
       authorizedColumnIds = Set<ColumnId>.unmodifiable(
         authorizedColumnIds.take(257),
       ) {
    if (ref.value.isEmpty ||
        requestId.isEmpty ||
        projectId.isEmpty ||
        principalId.isEmpty ||
        (roleId?.isEmpty ?? false) ||
        modelRevision < 0 ||
        this.sources.isEmpty ||
        this.sources.length > 64 ||
        this.sources.any(
          (source) => source.generation.projectId != projectId,
        ) ||
        this.sources
                .map((source) => source.generation.sourceId)
                .toSet()
                .length !=
            this.sources.length ||
        this.authorizedColumnIds.isEmpty ||
        this.authorizedColumnIds.length > 256 ||
        batch.columns.isEmpty ||
        batch.columns.length > 256 ||
        batch.columns.map((column) => column.id).toSet().length !=
            batch.columns.length ||
        batch.columns.any(
          (column) => !this.authorizedColumnIds.contains(column.id),
        ) ||
        batch.rows.length > 1000 ||
        batch.rows.any((row) => row.length != batch.columns.length) ||
        measuredBytes < 0 ||
        measuredBytes > 2 * 1024 * 1024) {
      throw ArgumentError('Invalid bounded query result shape.');
    }
    final cursor = batch.continuation;
    if (cursor != null &&
        (cursor.isEmpty || cursor.length > 2048 || cursor.contains('\u0000'))) {
      throw ArgumentError('Invalid result continuation.');
    }
  }

  final QueryResultRef ref;
  final RequestId requestId;
  final ProjectId projectId;
  final String principalId;
  final RoleId? roleId;
  final int modelRevision;
  final List<QuerySourceProvenance> sources;
  final Set<ColumnId> authorizedColumnIds;
  final QueryBatch batch;
  final int measuredBytes;
  final DateTime expiresAt;

  bool get complete => !batch.partial && batch.continuation == null;
}

enum QueryResultRevocationReason {
  grantChanged,
  profileChanged,
  privacyChanged,
  modelChanged,
  expired,
  released,
}

final class QueryResultRevocation {
  const QueryResultRevocation({required this.ref, required this.reason});
  final QueryResultRef ref;
  final QueryResultRevocationReason reason;
}

/// Implemented by D03 and injected from the composition root. No caller
/// constructs a trusted lease or approves its own reference. Registry resolve
/// MUST verify context, current generation, grants, privacy and row/byte
/// bounds before return. Revalidation never trusts a caller-supplied lease.
abstract interface class AuthorizedQueryResultsPort {
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  );

  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  );

  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref,
    OperationContext context,
  );

  Stream<QueryResultRevocation> watchRevocations(OperationContext context);

  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  );
}

/// Carries the exact result references used by the projection. It is still
/// necessary to revalidate every ref at the render boundary and hide stale
/// output when authorization changes; this DTO cannot certify itself.
final class AuthorizedVisualData {
  AuthorizedVisualData({
    required this.data,
    required List<QueryResultRef> results,
  }) : results = List<QueryResultRef>.unmodifiable(results.take(257)) {
    if (this.results.isEmpty ||
        this.results.length > 256 ||
        this.results.map((ref) => ref.value).toSet().length !=
            this.results.length) {
      throw ArgumentError('Invalid visual result reference list.');
    }
  }

  final VisualData data;
  final List<QueryResultRef> results;
}

/// Production preparation must resolve all references through the injected
/// D03 authority before processing and again before publishing. Raw-batch
/// VisualizationPort methods remain pure/fixture-only until trusted binding.
abstract interface class AuthorizedVisualizationPort {
  Future<EngineResult<AuthorizedVisualData>> prepareAuthorized(
    VisualSpec spec,
    Stream<QueryResultRef> results,
    OperationContext context,
  );
}
