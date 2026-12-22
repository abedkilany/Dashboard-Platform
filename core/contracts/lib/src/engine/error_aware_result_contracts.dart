import '../operation/operation_context.dart';
import '../security/source_invalidation.dart';
import 'authorized_result_contracts.dart';
import 'engine_contract.dart';
import 'engine_port_types.dart';
import 'read_authority_contracts.dart';

/// Shared page boundary R2. A conversion/operator error is not a real null.
final class ResultCellIssue {
  const ResultCellIssue({
    required this.rowIndex,
    required this.columnId,
    required this.code,
  });

  final int rowIndex;
  final ColumnId columnId;
  final String code;
}

/// Shape only, not authorization. The masked batch is available solely to
/// error-aware computation; raw readers must use [requireCleanBatch].
final class ErrorAwareResultPage {
  ErrorAwareResultPage({
    required QueryBatch maskedBatch,
    required List<ResultCellIssue> issues,
  }) : _maskedBatch = maskedBatch,
       issues = List<ResultCellIssue>.unmodifiable(issues.take(maxIssues + 1)) {
    measuredBytes = _validateAndMeasure();
  }

  static const maxRows = 1000;
  static const maxColumns = 256;
  static const maxIssues = 4096;
  static const maxBytes = 2 * 1024 * 1024;
  static const safeCodes = <String>{
    'conversion.invalid',
    'conversion.overflow',
    'operator.domain',
    'operator.error',
  };

  final QueryBatch _maskedBatch;
  final List<ResultCellIssue> issues;
  late final int measuredBytes;

  bool get complete =>
      !_maskedBatch.partial && _maskedBatch.continuation == null;
  bool get hasErrors => issues.isNotEmpty;

  /// Only D04/D03 and error-aware projection adapters may use this accessor.
  /// The issue side channel must travel with the page, never separately.
  QueryBatch get maskedBatchForErrorAwareProcessing => _maskedBatch;

  QueryBatch requireCleanBatch() {
    if (hasErrors) throw StateError('Result requires error-aware processing.');
    return _maskedBatch;
  }

  int _validateAndMeasure() {
    final batch = _maskedBatch;
    if (batch.columns.isEmpty ||
        batch.columns.length > maxColumns ||
        batch.rows.length > maxRows ||
        issues.length > maxIssues ||
        batch.warnings.length > 32) {
      throw ArgumentError('Invalid error-aware page limits.');
    }
    var bytes = 32;
    void add(int count) {
      bytes += count;
      if (bytes > maxBytes) {
        throw ArgumentError('Error-aware result page exceeds byte budget.');
      }
    }

    // Conservative UTF-8 upper bound, including framing overhead.
    void text(String value) => add(value.length * 3 + 8);
    final columns = <String, int>{};
    for (var i = 0; i < batch.columns.length; i++) {
      final column = batch.columns[i];
      if (column.id.isEmpty ||
          column.id.length > 4096 ||
          column.id.contains('\u0000') ||
          columns.containsKey(column.id)) {
        throw ArgumentError('Invalid error-aware result column.');
      }
      columns[column.id] = i;
      text(column.id);
      text(column.name);
      text(column.logicalType);
      add(8);
    }
    for (final row in batch.rows) {
      if (row.length != columns.length) {
        throw ArgumentError('Invalid error-aware result row.');
      }
      add(8);
      for (final value in row) {
        add(8);
        switch (value) {
          case NullValue():
          case BooleanValue():
            break;
          case IntegerValue(:final value):
            text(value.toString());
          case DecimalValue(:final value):
            text(value);
          case TextValue(:final value):
            text(value);
          case DateTimeValue(:final value):
            text(value.toUtc().toIso8601String());
          case DateOnlyValue(:final value):
            text(value);
          case TimeOnlyValue(:final value):
            text(value);
          case BinaryValue(:final value):
            add(value.length);
        }
      }
    }
    final cursor = batch.continuation;
    if (cursor != null) {
      if (cursor.isEmpty || cursor.length > 2048 || cursor.contains('\u0000')) {
        throw ArgumentError('Invalid error-aware continuation.');
      }
      text(cursor);
    }
    for (final warning in batch.warnings) {
      if (warning.isEmpty || warning.length > 256) {
        throw ArgumentError('Invalid bounded result warning.');
      }
      text(warning);
    }
    final seen = <(int, String)>{};
    for (final issue in issues) {
      final index = columns[issue.columnId];
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= batch.rows.length ||
          index == null ||
          !safeCodes.contains(issue.code) ||
          !seen.add((issue.rowIndex, issue.columnId)) ||
          batch.rows[issue.rowIndex][index] is! NullValue) {
        throw ArgumentError('Invalid or unmasked result cell issue.');
      }
      add(16);
      text(issue.columnId);
      text(issue.code);
    }
    return bytes;
  }
}

/// Exact database-scoped provenance. Multiple databases of a single source
/// must retain distinct schema tuples instead of merging their revisions.
final class ResultSchemaProvenance {
  ResultSchemaProvenance({
    required this.session,
    required this.generation,
    required this.databaseId,
    required this.schemaRevision,
    required this.schemaFingerprint,
    required this.privacy,
    required List<PermissionGrantRef> grants,
  }) : grants = List<PermissionGrantRef>.unmodifiable(grants.take(257)) {
    validateResolvedGeneration(generation);
    if (session.value.isEmpty ||
        databaseId.isEmpty ||
        databaseId.length > 4096 ||
        schemaRevision < 1 ||
        schemaFingerprint.isEmpty ||
        schemaFingerprint.length > 4096 ||
        privacy.generation != generation ||
        this.grants.isEmpty ||
        this.grants.length > 256 ||
        this.grants.map((grant) => grant.value).toSet().length !=
            this.grants.length) {
      throw ArgumentError('Invalid database-scoped result provenance.');
    }
  }

  final SessionRef session;
  final SourceGenerationStamp generation;
  final DatabaseId databaseId;
  final int schemaRevision;
  final String schemaFingerprint;
  final SourcePrivacyStamp privacy;
  final List<PermissionGrantRef> grants;
}

/// Shape returned only by current D03 registry resolution. A public
/// constructor never issues a reference or establishes trusted lineage.
final class ResultPageLease {
  ResultPageLease({
    required this.ref,
    required this.requestId,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.intent,
    required List<ResultSchemaProvenance> schemas,
    required Set<ColumnId> authorizedColumnIds,
    required List<QueryResultRef> parentResults,
    required this.page,
    required this.expiresAt,
    this.executionId,
    this.pageOrdinal = 0,
    this.requestedCursor,
    this.queryPlanIdentity,
    this.transformPlanIdentity,
  }) : schemas = List<ResultSchemaProvenance>.unmodifiable(schemas.take(65)),
       authorizedColumnIds = Set<ColumnId>.unmodifiable(
         authorizedColumnIds.take(257),
       ),
       parentResults = List<QueryResultRef>.unmodifiable(
         parentResults.take(257),
       ) {
    if (requestId.isEmpty ||
        projectId.isEmpty ||
        principalId.isEmpty ||
        (roleId?.isEmpty ?? false) ||
        modelRevision < 0 ||
        this.schemas.isEmpty ||
        this.schemas.length > 64 ||
        this.schemas.any((item) => item.generation.projectId != projectId) ||
        this.schemas
                .map((item) => (item.generation.sourceId, item.databaseId))
                .toSet()
                .length !=
            this.schemas.length ||
        this.authorizedColumnIds.isEmpty ||
        this.authorizedColumnIds.length > 256 ||
        this.parentResults.length > 256 ||
        this.parentResults.map((item) => item.value).toSet().length !=
            this.parentResults.length ||
        this.parentResults.any((item) => item.value == ref.value) ||
        page.maskedBatchForErrorAwareProcessing.columns.any(
          (column) => !this.authorizedColumnIds.contains(column.id),
        ) ||
        (intent == ResultReadIntent.preview &&
            (this.parentResults.isNotEmpty || page.hasErrors)) ||
        (page.hasErrors && this.parentResults.isEmpty)) {
      throw ArgumentError('Invalid error-aware result lease shape.');
    }
    if ((executionId != null && !_validExecutionId(executionId!)) ||
        pageOrdinal < 0 ||
        pageOrdinal > 255 ||
        (requestedCursor != null &&
            (requestedCursor!.isEmpty ||
                requestedCursor!.length > 2048 ||
                requestedCursor!.contains('\u0000'))) ||
        (pageOrdinal == 0 && requestedCursor != null) ||
        (pageOrdinal > 0 && (executionId == null || requestedCursor == null))) {
      throw ArgumentError('Invalid query result page-chain identity.');
    }
  }

  final QueryResultRef ref;
  final RequestId requestId;
  final ProjectId projectId;
  final String principalId;
  final RoleId? roleId;
  final int modelRevision;
  final ResultReadIntent intent;
  final List<ResultSchemaProvenance> schemas;
  final Set<ColumnId> authorizedColumnIds;
  final List<QueryResultRef> parentResults;
  final ErrorAwareResultPage page;
  final DateTime expiresAt;
  final String? executionId;
  final int pageOrdinal;
  final String? requestedCursor;
  final QueryPlanIdentity? queryPlanIdentity;
  final TransformPlanIdentity? transformPlanIdentity;
}

bool _validExecutionId(String value) =>
    RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(value);

/// D04 computes bounded pages. The caller must bind trusted resolved inputs.
/// The computation alone cannot issue a live result reference.
abstract interface class ErrorAwareTransformationPort {
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(
    TransformPlan plan,
    Map<String, ErrorAwareResultPage> declaredInputs,
    OperationContext context,
  );
}

/// D03 extends its existing authorized result registry, not a second
/// independent authority. Every resolution rechecks exact lineage and intent.
/// Raw R1 resolveCurrentResult must deny an error-bearing result.
abstract interface class ErrorAwareQueryResultsPort
    implements AuthorizedQueryResultsPort {
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  );

  /// Retains one consumer-owned lease after current authority is revalidated.
  /// The returned handle releases only this ownership relationship.
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(
    QueryResultRef ref,
    OperationContext context,
  );

  Future<EngineResult<void>> releaseResultOwnership(
    QueryResultOwnershipRef ownership,
    OperationContext context,
  );

  Stream<EngineResult<QueryResultRef>> deriveAuthorized(
    TransformPlanIdentity planIdentity,
    TransformPlan plan,
    Map<String, List<QueryResultRef>> declaredInputs,
    OperationContext context,
  );
}
