import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Current local dataset authority for one immutable imported dataset.
/// The port is the authority; this value is only a checked resolution result.
final class ImportedDatasetAuthoritySnapshot {
  ImportedDatasetAuthoritySnapshot({
    required this.datasetId,
    required this.sourceId,
    required this.datasetRevision,
    required this.rowCount,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.session,
    required this.generation,
    required this.schema,
    required List<PermissionGrantSnapshot> grants,
    required this.privacy,
  }) : grants = List<PermissionGrantSnapshot>.unmodifiable(grants) {
    if (datasetId.isEmpty ||
        sourceId.isEmpty ||
        datasetRevision < 1 ||
        rowCount < 0 ||
        principalId.isEmpty ||
        (roleId?.isEmpty ?? false) ||
        modelRevision < 0 ||
        session.value.isEmpty ||
        generation.sourceId != sourceId ||
        generation.projectId.isEmpty ||
        schema.sourceId != sourceId ||
        schema.databaseId != datasetId ||
        schema.revision != datasetRevision ||
        schema.fingerprint.isEmpty ||
        schema.nextCursor != null ||
        schema.tables.length != 1 ||
        schema.tables.single.id != datasetId ||
        schema.tables.single.columns.isEmpty ||
        schema.tables.single.columns.length > 256 ||
        schema.tables.single.columns
                .map((column) => column.id)
                .toSet()
                .length !=
            schema.tables.single.columns.length ||
        grants.length != 1 ||
        privacy.generation != generation) {
      throw ArgumentError('Invalid imported dataset authority snapshot.');
    }
    final grant = grants.single;
    if (grant.session.value != session.value ||
        grant.generation != generation ||
        grant.scope.resource.kind != ReadPermissionOperations.tableResource ||
        grant.scope.resource.id != datasetId ||
        grant.scope.operations.length != 1 ||
        grant.scope.operations.single != ReadPermissionOperations.importRead) {
      throw ArgumentError('Invalid imported dataset read grant.');
    }
  }

  final String datasetId;
  final String sourceId;
  final int datasetRevision;
  final int rowCount;
  final String principalId;
  final String? roleId;
  final int modelRevision;
  final SessionRef session;
  final SourceGenerationStamp generation;
  final SchemaSnapshot schema;
  final List<PermissionGrantSnapshot> grants;
  final SourcePrivacyStamp privacy;

  bool sameAuthorityAs(ImportedDatasetAuthoritySnapshot other) =>
      datasetId == other.datasetId &&
      sourceId == other.sourceId &&
      datasetRevision == other.datasetRevision &&
      rowCount == other.rowCount &&
      principalId == other.principalId &&
      roleId == other.roleId &&
      modelRevision == other.modelRevision &&
      session.value == other.session.value &&
      generation == other.generation &&
      schema.schemaVersion == other.schema.schemaVersion &&
      schema.sourceId == other.schema.sourceId &&
      schema.databaseId == other.schema.databaseId &&
      schema.revision == other.schema.revision &&
      schema.fingerprint == other.schema.fingerprint &&
      schema.visibility == other.schema.visibility &&
      schema.tables.length == other.schema.tables.length &&
      schema.tables.indexed.every(
        (entry) => _sameTable(entry.$2, other.schema.tables[entry.$1]),
      ) &&
      _samePrivacy(privacy, other.privacy) &&
      grants.length == other.grants.length &&
      grants.indexed.every(
        (entry) => _sameGrant(entry.$2, other.grants[entry.$1]),
      );

  static bool _samePrivacy(SourcePrivacyStamp left, SourcePrivacyStamp right) =>
      left.generation == right.generation &&
      left.label == right.label &&
      left.policyRevision == right.policyRevision &&
      left.labelRevision == right.labelRevision &&
      left.purposeId == right.purposeId &&
      left.audienceId == right.audienceId &&
      left.evidenceId == right.evidenceId;

  static bool _sameGrant(
    PermissionGrantSnapshot left,
    PermissionGrantSnapshot right,
  ) =>
      left.ref.value == right.ref.value &&
      left.session.value == right.session.value &&
      left.generation == right.generation &&
      left.principalId == right.principalId &&
      left.roleId == right.roleId &&
      left.scope.resource.kind == right.scope.resource.kind &&
      left.scope.resource.id == right.scope.resource.id &&
      left.scope.schemaVersion == right.scope.schemaVersion &&
      left.scope.operations.join('\u0000') ==
          right.scope.operations.join('\u0000') &&
      left.policyRevision == right.policyRevision &&
      left.grantRevision == right.grantRevision &&
      left.expiresAt == right.expiresAt;

  static bool _sameTable(SchemaTable left, SchemaTable right) =>
      left.id == right.id &&
      left.physicalName == right.physicalName &&
      left.objectKind == right.objectKind &&
      left.columns.length == right.columns.length &&
      left.columns.indexed.every((entry) {
        final other = right.columns[entry.$1];
        final column = entry.$2;
        return column.id == other.id &&
            column.physicalName == other.physicalName &&
            column.logicalType == other.logicalType &&
            column.nullable == other.nullable;
      });
}

/// Trusted local import adapter. It must resolve the current dataset, source
/// session/generation, exact import grant, schema revision and privacy evidence
/// from owned state. Callers cannot establish authority by supplying a DTO.
abstract interface class ImportedDatasetAuthorityPort {
  Future<EngineResult<ImportedDatasetAuthoritySnapshot>> resolveCurrent({
    required String datasetId,
    required OperationContext context,
  });

  Future<EngineResult<ImportedDatasetAuthoritySnapshot>> reauthorize({
    required ImportedDatasetAuthoritySnapshot expected,
    required OperationContext context,
  });
}

typedef ReadRegisteredImportedDataset =
    Future<EngineResult<QueryBatch>> Function({
      required ImportedDatasetAuthoritySnapshot authority,
      required int rowLimit,
      required OperationContext context,
    });

typedef RegisterCurrentImportedPage =
    Future<EngineResult<QueryResultRef>> Function(
      ResultPageLease page,
      ImportedDatasetAuthoritySnapshot authority,
      OperationContext context,
    );

/// Registers a complete, bounded import snapshot with current lineage. Large
/// datasets fail explicitly here; this class never registers a truncated input
/// for composite evaluation. Provider queries use their separate execution path.
final class RegisteredImportedDatasetExecution {
  RegisteredImportedDatasetExecution({
    required this.authority,
    required this.readDataset,
    this.maxRows = 1000,
  }) {
    if (maxRows < 1 || maxRows > 1000) {
      throw ArgumentError('Imported result row bound must be 1..1000.');
    }
  }

  final ImportedDatasetAuthorityPort authority;
  final ReadRegisteredImportedDataset readDataset;
  final int maxRows;
  final Random _random = Random.secure();

  Future<EngineResult<QueryResultRef>> execute({
    required String datasetId,
    required OperationContext context,
    required RegisterCurrentImportedPage registerPage,
  }) async {
    try {
      context.checkActive();
      if (datasetId.isEmpty ||
          context.projectId == null ||
          context.principalId == null ||
          context.roleId == null ||
          context.modelRevision == null ||
          context.budget == null ||
          context.budget!.maxRows < 1 ||
          context.budget!.maxBytes < 1 ||
          context.sourceScope.length != 1) {
        return _denied('import.scope_unavailable');
      }
      final resolved = await authority.resolveCurrent(
        datasetId: datasetId,
        context: context,
      );
      context.checkActive();
      if (resolved is! EngineSuccess<ImportedDatasetAuthoritySnapshot>) {
        return _denied('import.authority_unavailable');
      }
      final current = resolved.value;
      if (!_matchesScope(current, context) ||
          current.datasetId != datasetId ||
          current.rowCount > maxRows ||
          current.rowCount > (context.budget?.maxRows ?? maxRows) ||
          current.rowCount > 1000) {
        return _denied('import.dataset_bound_exceeded');
      }

      final read = await readDataset(
        authority: current,
        rowLimit: min(maxRows, context.budget?.maxRows ?? maxRows),
        context: context,
      );
      context.checkActive();
      if (read is! EngineSuccess<QueryBatch> ||
          !_matchesBatch(current, read.value)) {
        return _denied('import.dataset_read_unavailable');
      }

      final after = await authority.reauthorize(
        expected: current,
        context: context,
      );
      context.checkActive();
      if (after is! EngineSuccess<ImportedDatasetAuthoritySnapshot> ||
          !current.sameAuthorityAs(after.value)) {
        return _denied('import.authority_changed');
      }

      final now = DateTime.now().toUtc();
      var expiry = now.add(const Duration(seconds: 30));
      if (context.deadlineUtc.isBefore(expiry)) expiry = context.deadlineUtc;
      for (final grant in current.grants) {
        if (grant.expiresAt.isBefore(expiry)) expiry = grant.expiresAt;
      }
      if (!expiry.isAfter(now)) return _denied('import.authority_expired');
      final columns = current.schema.tables.single.columns;
      final page = ResultPageLease(
        ref: QueryResultRef(_newReference()),
        requestId: context.requestId,
        projectId: context.projectId!,
        principalId: context.principalId!,
        roleId: context.roleId,
        modelRevision: context.modelRevision!,
        intent: ResultReadIntent.importData,
        schemas: <ResultSchemaProvenance>[
          ResultSchemaProvenance(
            session: current.session,
            generation: current.generation,
            databaseId: current.datasetId,
            schemaRevision: current.datasetRevision,
            schemaFingerprint: current.schema.fingerprint,
            privacy: current.privacy,
            grants: current.grants.map((grant) => grant.ref).toList(),
          ),
        ],
        authorizedColumnIds: columns.map((column) => column.id).toSet(),
        parentResults: const <QueryResultRef>[],
        page: ErrorAwareResultPage(maskedBatch: read.value, issues: const []),
        expiresAt: expiry,
      );
      if (page.page.measuredBytes > context.budget!.maxBytes) {
        return _denied('import.dataset_bound_exceeded');
      }
      context.checkActive();
      final registered = await registerPage(page, current, context);
      if (registered is! EngineSuccess<QueryResultRef>) {
        return EngineResult.failure(
          (registered as EngineFailed<QueryResultRef>).failure,
        );
      }
      return EngineResult.success(registered.value);
    } on OperationCancelled {
      return _denied('import.cancelled');
    } on OperationDeadlineExceeded {
      return _denied('import.deadline_exceeded');
    } on Object {
      return _denied('import.registration_unavailable');
    }
  }

  bool _matchesScope(
    ImportedDatasetAuthoritySnapshot value,
    OperationContext context,
  ) =>
      context.projectId == value.generation.projectId &&
      context.sourceScope.length == 1 &&
      context.sourceScope.single == value.sourceId &&
      context.principalId == value.principalId &&
      context.roleId == value.roleId &&
      context.modelRevision == value.modelRevision &&
      value.privacy.generation == value.generation &&
      value.grants.single.principalId == context.principalId &&
      value.grants.single.roleId == context.roleId &&
      value.grants.single.expiresAt.isAfter(DateTime.now().toUtc());

  bool _matchesBatch(
    ImportedDatasetAuthoritySnapshot authority,
    QueryBatch batch,
  ) {
    final expected = authority.schema.tables.single.columns;
    if (batch.partial ||
        batch.continuation != null ||
        batch.rows.length != authority.rowCount ||
        batch.columns.length != expected.length ||
        batch.columns.any((column) => column.id.isEmpty) ||
        batch.rows.any((row) => row.length != batch.columns.length)) {
      return false;
    }
    return List<bool>.generate(
      expected.length,
      (index) =>
          batch.columns[index].id == expected[index].id &&
          batch.columns[index].name == expected[index].physicalName &&
          batch.columns[index].logicalType == expected[index].logicalType &&
          batch.columns[index].nullable == expected[index].nullable,
    ).every((matches) => matches);
  }

  String _newReference() =>
      base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(
      code: code,
      message: 'Current imported dataset authority is unavailable.',
    ),
  );
}
