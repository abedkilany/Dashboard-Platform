import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dashboard_query_engine/query_engine.dart'
    show
        ImportedDatasetAuthorityPort,
        ImportedDatasetAuthoritySnapshot,
        ImportedDatasetQuery;
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:file_picker/file_picker.dart';

import 'local_import_reader.dart';
import 'project_permission_router.dart';
import 'source_privacy_router.dart';

/// Authoritative persisted metadata for one immutable local dataset. This is
/// not itself query authority; callers must still bind it to current privacy
/// evidence and reauthorize the same owner and dataset before publication.
final class LocalImportDatasetAuthorityRecord {
  LocalImportDatasetAuthorityRecord({
    required this.id,
    required this.projectId,
    required this.sourceId,
    required this.rowCount,
    required this.datasetRevision,
    required this.createdAtUtc,
    required List<QueryColumn> columns,
  }) : columns = List<QueryColumn>.unmodifiable(columns);

  final String id;
  final String projectId;
  final String sourceId;
  final int rowCount;
  final int datasetRevision;
  final DateTime createdAtUtc;
  final List<QueryColumn> columns;
}

final class NativeLocalImport implements LocalSourcePrivacyAuthority {
  NativeLocalImport({
    required Directory appPrivateDirectory,
    required this.authorize,
    required this.sourceId,
    required OperationContext ownerContext,
    required Future<SecretMaterial?> Function() readEncryptionKey,
  }) : _database = NativeLocalDatasetDatabase.encrypted(
         _projectDirectory(appPrivateDirectory, ownerContext.projectId),
         readEncryptionKey,
       ),
       _inputLimit = ProjectLocalDatasetStore.maxInputBytes,
       _owner = (
         ownerContext.projectId,
         ownerContext.principalId,
         ownerContext.roleId,
       );

  final NativeLocalDatasetDatabase _database;
  final AuthorizeLocalDataset authorize;
  final String sourceId;
  final int _inputLimit;
  final (String?, String?, String?) _owner;
  final _random = Random.secure();
  late final SessionRef _session = SessionRef(_randomId());
  final Map<String, PermissionGrantSnapshot> _activeImportGrants = {};
  Future<LocalDatasetRef?>? _active;
  OperationContext? _activeContext;
  bool _closed = false;
  final _queries = <Completer<void>, CancellationToken>{};

  @override
  String get localSourceId => sourceId;

  @override
  bool ownsGeneration(SourceGenerationStamp generation) =>
      !_closed &&
      generation.projectId == _owner.$1 &&
      generation.profileId == 'local-import' &&
      generation.sourceId == sourceId;

  Future<LocalDatasetRef?> pickAndImport(
    LocalImportFormat format,
    OperationContext context,
  ) async {
    context.checkActive();
    final projectId = context.projectId;
    final principalId = context.principalId;
    final roleId = context.roleId;
    if (_closed ||
        _active != null ||
        projectId == null ||
        projectId.isEmpty ||
        principalId == null ||
        principalId.isEmpty ||
        roleId == null ||
        roleId.isEmpty ||
        !_owns(context) ||
        sourceId.isEmpty ||
        !context.sourceScope.contains(sourceId)) {
      throw const LocalDatasetException('scope_denied');
    }

    _activeContext = context;
    final active = _pickAndImport(format, context);
    _active = active;
    try {
      return await active;
    } finally {
      _active = null;
      _activeContext = null;
    }
  }

  Future<LocalDatasetRef?> _pickAndImport(
    LocalImportFormat format,
    OperationContext context,
  ) async {
    await initializeSourceAuthority(context);
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: [format.name],
    );
    context.checkActive();
    if (file == null) return null;
    if (file.extension?.toLowerCase() != format.name) {
      throw const LocalDatasetException('unsupported_file');
    }
    final input = InputRef(
      List<String>.generate(
        16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join(),
    );
    final store = composeSqliteLocalImport(
      database: _database.port,
      openInput: (candidate, operation) {
        operation.checkActive();
        if (!identical(candidate, input) || !identical(operation, context)) {
          throw const LocalDatasetException('input_unavailable');
        }
        return file.readAsByteStream();
      },
      authorize: authorize,
    );
    return store.importFile(
      input: input,
      format: format,
      sourceId: sourceId,
      context: context,
      byteLimit: _inputLimit,
    );
  }

  /// Persists the default-private owner authority before the first dataset is
  /// published. A different owner cannot adopt an existing local source.
  Future<SourceGenerationStamp> initializeSourceAuthority(
    OperationContext context,
  ) async {
    final record = await _sourceAuthority(context, create: true);
    context.checkActive();
    return _generation(record);
  }

  /// D03 queries the separately stored imported rows through the same current
  /// read authority as the import service.
  Future<EngineResult<QueryBatch>> query({
    required LocalDatasetRef dataset,
    required QueryPlan plan,
    required int offset,
    required int limit,
    required OperationContext context,
  }) async {
    if (_closed ||
        !_owns(context) ||
        dataset.sourceId != sourceId ||
        _queries.length >= 4)
      return _queryDenied;
    final completion = Completer<void>();
    _queries[completion] = context.cancellation;
    final store = _readStore();
    try {
      await _sourceAuthority(context, create: false);
      final schema = await store.describe(dataset, context);
      return await const ImportedDatasetQuery().execute(
        plan: plan,
        sourceId: dataset.sourceId,
        tableId: dataset.id,
        schema: schema,
        offset: offset,
        pageLimit: limit,
        context: context,
        readPage:
            ({
              required projection,
              required offset,
              required limit,
              required context,
            }) => store.readPage(
              ref: dataset,
              projection: projection,
              offset: offset,
              limit: limit,
              context: context,
            ),
      );
    } on Object {
      return _queryDenied;
    } finally {
      _queries.remove(completion);
      completion.complete();
    }
  }

  /// Reads the persisted imported schema through current source authorization.
  Future<List<QueryColumn>> describe(
    LocalDatasetRef dataset,
    OperationContext context,
  ) async {
    if (_closed || !_owns(context) || dataset.sourceId != sourceId) {
      throw const LocalDatasetException('scope_denied');
    }
    context.checkActive();
    await _sourceAuthority(context, create: false);
    return _readStore().describe(dataset, context);
  }

  /// Reads the persisted immutable dataset record and authorized stable schema
  /// for a future typed import-authority binder. The ACL and schema are checked
  /// on both sides of the metadata read to reject concurrent delete/reimport.
  Future<LocalImportDatasetAuthorityRecord> resolveAuthorityRecord(
    LocalDatasetRef dataset,
    OperationContext context,
  ) async {
    if (_closed ||
        !_owns(context) ||
        dataset.sourceId != sourceId ||
        dataset.id.isEmpty ||
        !context.sourceScope.contains(sourceId)) {
      throw const LocalDatasetException('scope_denied');
    }
    await _sourceAuthority(context, create: false);
    final store = _readStore();
    final before = await store.describe(dataset, context);
    context.checkActive();
    final record = await _database.port.transaction((transaction) async {
      await transaction.ensureSchema();
      return transaction.findDataset(dataset.id, context.projectId!);
    });
    context.checkActive();
    if (record == null ||
        record.id != dataset.id ||
        record.projectId != context.projectId ||
        record.sourceId != sourceId ||
        record.rowCount != dataset.rows ||
        record.rowCount < 0 ||
        !record.createdAtUtc.isUtc) {
      throw const LocalDatasetException('dataset_authority_changed');
    }
    final after = await store.describe(dataset, context);
    context.checkActive();
    final currentRecord = await _database.port.transaction((transaction) async {
      await transaction.ensureSchema();
      return transaction.findDataset(dataset.id, context.projectId!);
    });
    context.checkActive();
    if (!_sameColumns(before, after) ||
        currentRecord == null ||
        currentRecord.id != record.id ||
        currentRecord.projectId != record.projectId ||
        currentRecord.sourceId != record.sourceId ||
        currentRecord.rowCount != record.rowCount ||
        currentRecord.datasetRevision != record.datasetRevision ||
        currentRecord.createdAtUtc != record.createdAtUtc) {
      throw const LocalDatasetException('dataset_authority_changed');
    }
    return LocalImportDatasetAuthorityRecord(
      id: record.id,
      projectId: record.projectId,
      sourceId: record.sourceId,
      rowCount: record.rowCount,
      datasetRevision: record.datasetRevision,
      createdAtUtc: record.createdAtUtc,
      columns: after,
    );
  }

  Future<LocalImportDatasetAuthorityRecord> resolveAuthorityRecordById(
    String datasetId,
    OperationContext context,
  ) async {
    if (datasetId.isEmpty ||
        datasetId.length > 256 ||
        datasetId.contains('\u0000')) {
      throw const LocalDatasetException('scope_denied');
    }
    final record = await _datasetRecord(datasetId, context);
    return resolveAuthorityRecord(
      LocalDatasetRef(
        id: record.id,
        sourceId: record.sourceId,
        rows: record.rowCount,
      ),
      context,
    );
  }

  Future<LocalDatasetSqlRecord> _datasetRecord(
    String datasetId,
    OperationContext context,
  ) async {
    if (_closed ||
        !_owns(context) ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != sourceId) {
      throw const LocalDatasetException('scope_denied');
    }
    await _sourceAuthority(context, create: false);
    if (!await authorize(
      LocalDatasetOperation.readData,
      sourceId,
      datasetId,
      context,
    )) {
      throw const LocalDatasetException('authorization_denied');
    }
    context.checkActive();
    final record = await _database.port.transaction((transaction) async {
      await transaction.ensureSchema();
      return transaction.findDataset(datasetId, context.projectId!);
    });
    context.checkActive();
    if (record == null || record.sourceId != sourceId) {
      throw const LocalDatasetException('dataset_unavailable');
    }
    return record;
  }

  Future<LocalDatasetSourceAuthorityRecord> _sourceAuthority(
    OperationContext context, {
    required bool create,
  }) async {
    if (_closed ||
        !_owns(context) ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != sourceId) {
      throw const LocalDatasetException('scope_denied');
    }
    final projectId = context.projectId!;
    final transactionResult = await _database.port.transaction((
      transaction,
    ) async {
      await transaction.ensureSchema();
      if (transaction is! LocalDatasetSourceAuthorityTransaction) {
        throw const LocalDatasetException('authority_unavailable');
      }
      final authorityTransaction =
          transaction as LocalDatasetSourceAuthorityTransaction;
      var record = await authorityTransaction.findSourceAuthority(
        projectId,
        sourceId,
      );
      if (record == null) {
        if (!create ||
            await authorityTransaction.hasDatasetsForSource(
              projectId,
              sourceId,
            )) {
          throw const LocalDatasetException('authority_unavailable');
        }
        final candidate = LocalDatasetSourceAuthorityRecord(
          projectId: projectId,
          sourceId: sourceId,
          ownerPrincipalId: context.principalId!,
          ownerRoleId: context.roleId!,
          incarnationId: _randomId(),
          privacyEvidenceId: _randomId(),
          revision: 1,
          label: SourcePrivacyLabel.restricted.name,
          purposeId: 'local-import',
          audienceId: 'owner-only',
        );
        try {
          await authorityTransaction.insertSourceAuthority(candidate);
          record = candidate;
        } on Object {
          record = await authorityTransaction.findSourceAuthority(
            projectId,
            sourceId,
          );
          if (record == null) rethrow;
        }
      }
      return record;
    });
    context.checkActive();
    if (transactionResult.projectId != projectId ||
        transactionResult.sourceId != sourceId ||
        transactionResult.ownerPrincipalId != context.principalId ||
        transactionResult.ownerRoleId != context.roleId ||
        !isValidProfileIncarnationId(transactionResult.incarnationId) ||
        !RegExp(r'^[a-f0-9]{32}$')
            .hasMatch(transactionResult.privacyEvidenceId) ||
        transactionResult.revision < 1 ||
        transactionResult.label != SourcePrivacyLabel.restricted.name ||
        transactionResult.purposeId != 'local-import' ||
        transactionResult.audienceId != 'owner-only') {
      throw const LocalDatasetException('authority_unavailable');
    }
    return transactionResult;
  }

  SourceGenerationStamp _generation(LocalDatasetSourceAuthorityRecord record) =>
      SourceGenerationStamp(
        projectId: record.projectId,
        profileId: 'local-import',
        incarnationId: record.incarnationId,
        profileRevision: record.revision,
        sourceId: record.sourceId,
      );

  SourcePrivacyStamp _privacyStamp(LocalDatasetSourceAuthorityRecord record) =>
      SourcePrivacyStamp(
        generation: _generation(record),
        label: SourcePrivacyLabel.restricted,
        policyRevision: record.revision,
        labelRevision: record.revision,
        purposeId: record.purposeId,
        audienceId: record.audienceId,
        evidenceId: record.privacyEvidenceId,
      );

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    try {
      final record = await _sourceAuthority(context, create: false);
      if (_generation(record) != generation) return null;
      return _privacyStamp(record);
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return null;
    }
  }

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async {
    final current = await resolveCurrent(stamp.generation, context);
    if (current == null ||
        current.evidenceId != stamp.evidenceId ||
        current.policyRevision != stamp.policyRevision ||
        current.labelRevision != stamp.labelRevision ||
        current.label != stamp.label ||
        current.purposeId != stamp.purposeId ||
        current.audienceId != stamp.audienceId) {
      return const SourcePrivacyAuthorization(
        state: SourcePrivacyAuthorizationState.denied,
        evidenceId: '',
        policyRevision: 0,
      );
    }
    return SourcePrivacyAuthorization(
      state: SourcePrivacyAuthorizationState.granted,
      evidenceId: current.evidenceId,
      policyRevision: current.policyRevision,
    );
  }

  bool _sameColumns(List<QueryColumn> left, List<QueryColumn> right) =>
      left.length == right.length &&
      left.indexed.every((entry) {
        final column = entry.$2;
        final other = right[entry.$1];
        return column.id == other.id &&
            column.name == other.name &&
            column.logicalType == other.logicalType &&
            column.nullable == other.nullable;
      });

  SqliteLocalDatasetStore _readStore() => SqliteLocalDatasetStore(
    database: _database.port,
    readInput: (_, _, _, _) =>
        throw const LocalDatasetException('input_unavailable'),
    authorize: authorize,
  );

  static const _queryDenied = EngineResult<QueryBatch>.failure(
    EngineFailure(
      code: 'query.imported_source_unavailable',
      message: 'The current imported source query is unavailable.',
    ),
  );

  bool _owns(OperationContext context) =>
      (context.projectId, context.principalId, context.roleId) == _owner;

  bool _ownsPermissionSession(SessionRef session) =>
      !_closed && session.value == _session.value;

  String _randomId() => List<String>.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static Directory _projectDirectory(Directory base, String? projectId) {
    if (projectId == null || projectId.isEmpty) {
      throw const LocalDatasetException('scope_denied');
    }
    final bytes = utf8.encode(projectId);
    if (bytes.length > 128) throw const LocalDatasetException('scope_denied');
    final suffix = base64Url.encode(bytes);
    return Directory.fromUri(base.absolute.uri.resolve('projects/$suffix/'));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _activeContext?.cancellation.cancel();
    final queries = Map.of(_queries);
    for (final token in queries.values) {
      token.cancel();
    }
    try {
      await _active;
    } on Exception {
      // The import caller receives the error. Close after its cleanup finishes.
    } finally {
      await Future.wait(queries.keys.map((query) => query.future));
      _activeImportGrants.clear();
      await _database.close();
    }
  }
}

/// Typed engine authority over the immutable, project-encrypted local dataset
/// store. Permission evidence comes from its persisted owner-only ACL record;
/// the host ACL callback is an additional exact dataset read recheck.
final class NativeImportedDatasetAuthority
    implements ImportedDatasetAuthorityPort, LocalPermissionAuthorizationPort {
  const NativeImportedDatasetAuthority(this.localImport);

  final NativeLocalImport localImport;

  @override
  bool ownsSession(SessionRef session) =>
      localImport._ownsPermissionSession(session);

  @override
  bool ownsGrant(PermissionGrantRef grant) => localImport
      ._activeImportGrants
      .values
      .any((snapshot) => snapshot.ref.value == grant.value);

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async {
    if (!ownsSession(session) ||
        scope.schemaVersion != 1 ||
        scope.resource.kind != ReadPermissionOperations.tableResource ||
        scope.resource.id.isEmpty ||
        scope.operations.length != 1 ||
        scope.operations.single != ReadPermissionOperations.importRead) {
      return _permissionDenied('permission.scope_unavailable');
    }
    final current = await resolveCurrent(
      datasetId: scope.resource.id,
      context: context,
    );
    if (current is! EngineSuccess<ImportedDatasetAuthoritySnapshot> ||
        current.value.session != session ||
        current.value.grants.length != 1 ||
        !_sameScope(current.value.grants.single.scope, scope)) {
      return _permissionDenied('permission.authority_unavailable');
    }
    return EngineResult<PermissionGrantRef>.success(
      current.value.grants.single.ref,
    );
  }

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    final expected = localImport._activeImportGrants.values
        .where((snapshot) => snapshot.ref.value == grant.value)
        .toList(growable: false);
    if (expected.length != 1) {
      return _permissionDenied('permission.grant_unavailable');
    }
    final snapshot = expected.single;
    if (!ownsSession(snapshot.session)) {
      return _permissionDenied('permission.session_unavailable');
    }
    final current = await resolveCurrent(
      datasetId: snapshot.scope.resource.id,
      context: context,
    );
    if (current is! EngineSuccess<ImportedDatasetAuthoritySnapshot> ||
        current.value.grants.length != 1 ||
        current.value.grants.single.ref.value != grant.value ||
        !_sameGrant(snapshot, current.value.grants.single)) {
      return _permissionDenied('permission.authority_changed');
    }
    return EngineResult<PermissionGrantSnapshot>.success(
      current.value.grants.single,
    );
  }

  Future<EngineResult<QueryBatch>> readDataset({
    required ImportedDatasetAuthoritySnapshot authority,
    required int rowLimit,
    required OperationContext context,
  }) async {
    try {
      final current = await reauthorize(expected: authority, context: context);
      if (current is! EngineSuccess<ImportedDatasetAuthoritySnapshot> ||
          rowLimit < authority.rowCount ||
          rowLimit < 1) {
        return _readDenied();
      }
      final dataset = await localImport.resolveAuthorityRecordById(
        authority.datasetId,
        context,
      );
      if (dataset.rowCount != authority.rowCount ||
          dataset.datasetRevision != authority.datasetRevision) {
        return _readDenied();
      }
      final plan = QueryPlan(
        sourceScopes: <String>[authority.sourceId],
        ast: RelationalQueryAst(
          schemaVersion: 2,
          fields: <String, Object?>{
            'op': 'scan',
            'tableId': authority.datasetId,
          },
        ),
        parameterValues: const <QueryParameter>[],
        projection: authority.schema.tables.single.columns
            .map((column) => column.id)
            .toList(growable: false),
        filters: const <QueryPredicate>[],
        aggregates: const <QueryAggregate>[],
        order: const <QuerySort>[],
        limit: rowLimit,
        securityScope: SecurityScope(
          principalId: authority.principalId,
          roleId: authority.roleId,
        ),
        revision: context.modelRevision!,
      );
      final result = await localImport.query(
        dataset: LocalDatasetRef(
          id: authority.datasetId,
          sourceId: authority.sourceId,
          rows: authority.rowCount,
        ),
        plan: plan,
        offset: 0,
        limit: rowLimit,
        context: context,
      );
      context.checkActive();
      final after = await reauthorize(expected: authority, context: context);
      if (after is! EngineSuccess<ImportedDatasetAuthoritySnapshot> ||
          result is! EngineSuccess<QueryBatch> ||
          !authority.sameAuthorityAs(after.value)) {
        return _readDenied();
      }
      return result;
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return _readDenied();
    }
  }

  @override
  Future<EngineResult<ImportedDatasetAuthoritySnapshot>> resolveCurrent({
    required String datasetId,
    required OperationContext context,
  }) async {
    try {
      final record = await localImport._sourceAuthority(context, create: false);
      final generation = localImport._generation(record);
      if (context.sourceScope.length != 1 ||
          context.sourceScope.single != localImport.sourceId ||
          context.modelRevision == null ||
          context.modelRevision! < 0) {
        return _denied('import.scope_unavailable');
      }
      final dataset = await localImport.resolveAuthorityRecordById(
        datasetId,
        context,
      );
      if (dataset.projectId != context.projectId ||
          dataset.sourceId != localImport.sourceId ||
          dataset.datasetRevision < 1 ||
          dataset.columns.isEmpty ||
          dataset.columns.length > 256 ||
          dataset.columns.map((column) => column.id).toSet().length !=
              dataset.columns.length) {
        return _denied('import.schema_unavailable');
      }
      final schemaColumns = <SchemaColumn>[
        for (final column in dataset.columns)
          SchemaColumn(
            id: column.id,
            physicalName: column.name,
            logicalType: column.logicalType,
            nullable: column.nullable,
          ),
      ];
      final fingerprint =
          'local:${dataset.id}:r${dataset.datasetRevision}:n${dataset.rowCount}';
      final schema = SchemaSnapshot(
        schemaVersion: 2,
        sourceId: dataset.sourceId,
        databaseId: dataset.id,
        tables: [
          SchemaTable(
            id: dataset.id,
            physicalName: 'ImportedData',
            objectKind: SchemaObjectKind.table,
            columns: schemaColumns,
          ),
        ],
        columns: const <SchemaColumn>[],
        keys: const <SchemaKey>[],
        revision: dataset.datasetRevision,
        fingerprint: fingerprint,
        visibility: SchemaVisibility.authorizedSubset,
      );
      final now = DateTime.now().toUtc();
      var expiry = now.add(const Duration(seconds: 30));
      if (context.deadlineUtc.isBefore(expiry)) expiry = context.deadlineUtc;
      final currentGrant = localImport._activeImportGrants[datasetId];
      final grant =
          currentGrant != null &&
              currentGrant.generation == generation &&
              currentGrant.principalId == record.ownerPrincipalId &&
              currentGrant.roleId == record.ownerRoleId &&
              currentGrant.scope.resource.kind ==
                  ReadPermissionOperations.tableResource &&
              currentGrant.scope.resource.id == datasetId &&
              currentGrant.scope.operations.length == 1 &&
              currentGrant.scope.operations.single ==
                  ReadPermissionOperations.importRead &&
              currentGrant.policyRevision == record.revision &&
              currentGrant.grantRevision == dataset.datasetRevision &&
              currentGrant.expiresAt.isAfter(now)
          ? currentGrant
          : PermissionGrantSnapshot(
              ref: PermissionGrantRef(localImport._randomId()),
              session: localImport._session,
              generation: generation,
              principalId: record.ownerPrincipalId,
              roleId: record.ownerRoleId,
              scope: RequiredScope(
                schemaVersion: 1,
                resource: SecurityResource(
                  kind: ReadPermissionOperations.tableResource,
                  id: datasetId,
                ),
                operations: const <String>[ReadPermissionOperations.importRead],
              ),
              policyRevision: record.revision,
              grantRevision: dataset.datasetRevision,
              checkedAt: now,
              expiresAt: expiry,
            );
      localImport._activeImportGrants[datasetId] = grant;
      final privacy = localImport._privacyStamp(record);
      return EngineResult.success(
        ImportedDatasetAuthoritySnapshot(
          datasetId: dataset.id,
          sourceId: dataset.sourceId,
          datasetRevision: dataset.datasetRevision,
          rowCount: dataset.rowCount,
          principalId: record.ownerPrincipalId,
          roleId: record.ownerRoleId,
          modelRevision: context.modelRevision!,
          session: localImport._session,
          generation: generation,
          schema: schema,
          grants: <PermissionGrantSnapshot>[grant],
          privacy: privacy,
        ),
      );
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return _denied('import.authority_unavailable');
    }
  }

  @override
  Future<EngineResult<ImportedDatasetAuthoritySnapshot>> reauthorize({
    required ImportedDatasetAuthoritySnapshot expected,
    required OperationContext context,
  }) async {
    try {
      final expectedGrant = expected.grants.single;
      if (expected.session.value != localImport._session.value ||
          expected.generation.sourceId != localImport.sourceId ||
          localImport._activeImportGrants[expected.datasetId]?.ref.value !=
              expectedGrant.ref.value ||
          !expectedGrant.expiresAt.isAfter(DateTime.now().toUtc())) {
        return _denied('import.authority_changed');
      }
      final current = await resolveCurrent(
        datasetId: expected.datasetId,
        context: context,
      );
      if (current is! EngineSuccess<ImportedDatasetAuthoritySnapshot> ||
          !expected.sameAuthorityAs(current.value)) {
        return _denied('import.authority_changed');
      }
      return current;
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return _denied('import.authority_unavailable');
    }
  }

  EngineResult<ImportedDatasetAuthoritySnapshot> _denied(String code) =>
      EngineResult.failure(
        EngineFailure(
          code: code,
          message: 'Current imported dataset authority is unavailable.',
        ),
      );

  EngineResult<QueryBatch> _readDenied() => const EngineResult.failure(
    EngineFailure(
      code: 'query.imported_source_unavailable',
      message: 'The current imported source query is unavailable.',
    ),
  );

  EngineResult<T> _permissionDenied<T>(String code) => EngineResult<T>.failure(
    EngineFailure(
      code: code,
      message: 'Current imported dataset permission is unavailable.',
    ),
  );

  bool _sameScope(RequiredScope left, RequiredScope right) =>
      left.schemaVersion == right.schemaVersion &&
      left.resource.kind == right.resource.kind &&
      left.resource.id == right.resource.id &&
      left.operations.length == right.operations.length &&
      left.operations.indexed.every(
        (entry) => entry.$2 == right.operations[entry.$1],
      );

  bool _sameGrant(
    PermissionGrantSnapshot left,
    PermissionGrantSnapshot right,
  ) =>
      left.ref.value == right.ref.value &&
      left.session.value == right.session.value &&
      left.generation == right.generation &&
      left.principalId == right.principalId &&
      left.roleId == right.roleId &&
      _sameScope(left.scope, right.scope) &&
      left.policyRevision == right.policyRevision &&
      left.grantRevision == right.grantRevision &&
      left.expiresAt == right.expiresAt;
}
