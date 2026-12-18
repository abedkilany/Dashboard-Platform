/// Execution mode is explicit so import and live query cannot share policy by
/// accident. Composite mode is a coordinator over separately authorized sources.
enum QueryExecutionMode { import, directQuery, composite }

final class ModeRequest {
  const ModeRequest({required this.mode, required this.readOnly,
    required this.grantActive, required this.generationCurrent,
    required this.privacyApproved, required this.sourceCount});
  final QueryExecutionMode mode;
  final bool readOnly, grantActive, generationCurrent, privacyApproved;
  final int sourceCount;
}

/// Fail-closed checks that are common to source execution modes.
final class QueryModePolicy {
  const QueryModePolicy();

  /// Boolean-only S01 inputs cannot authorize an S02 provider operation.
  void validate(ModeRequest request) {
    throw const ModeDenied('Boolean-only authorization is unsupported.');
  }

  /// Revalidates exact table scopes with D02 before source access. This path
  /// intentionally refuses cross-source composition until D03 has an
  /// authoritative current privacy-policy lookup.
  Future<void> validateAuthorized({
    required QueryExecutionMode mode,
    required SessionRef session,
    required List<RequiredScope> tableScopes,
    required List<PermissionGrantRef> grants,
    required PermissionAuthorizationPort authorization,
    required OperationContext context,
  }) async {
    context.checkActive();
    if (mode == QueryExecutionMode.composite) {
      throw const ModeDenied('Composite privacy authority is unavailable.');
    }
    if (context.projectId == null || context.projectId!.isEmpty ||
        context.principalId == null || context.principalId!.isEmpty ||
        context.sourceScope.length != 1 || tableScopes.isEmpty ||
        grants.length != tableScopes.length ||
        tableScopes.any((scope) =>
            scope.resource.kind != ReadPermissionOperations.tableResource ||
            scope.operations.isEmpty ||
            scope.operations.any((operation) => !const {
              ReadPermissionOperations.previewRead,
              ReadPermissionOperations.queryRead,
              ReadPermissionOperations.importRead,
            }.contains(operation))) ||
        tableScopes.map((scope) => scope.resource.id).toSet().length != tableScopes.length) {
      throw const ModeDenied('Exact table authorization is unavailable.');
    }
    final requiredOperation = mode == QueryExecutionMode.import
        ? ReadPermissionOperations.importRead
        : ReadPermissionOperations.queryRead;
    if (tableScopes.any((scope) => !scope.operations.contains(requiredOperation))) {
      throw const ModeDenied('The requested execution mode is not authorized.');
    }

    final requiredByTable = {
      for (final scope in tableScopes) scope.resource.id: scope.operations.toSet(),
    };
    final schemaVersions = {
      for (final scope in tableScopes) scope.resource.id: scope.schemaVersion,
    };
    final seenTables = <String>{};
    SourceGenerationStamp? currentGeneration;
    final now = DateTime.now().toUtc();
    for (final reference in grants) {
      context.checkActive();
      final result = await authorization.resolveCurrentGrant(reference, context);
      if (result is! EngineSuccess<PermissionGrantSnapshot>) {
        throw const ModeDenied('Current table authorization is unavailable.');
      }
      final grant = result.value;
      final tableId = grant.scope.resource.id;
      final sourceId = grant.generation.sourceId;
      currentGeneration ??= grant.generation;
      if (grant.session.value != session.value ||
          grant.generation != currentGeneration ||
          sourceId == null || !context.sourceScope.contains(sourceId) ||
          grant.generation.projectId != context.projectId ||
          grant.principalId != context.principalId ||
          grant.roleId != context.roleId ||
          grant.scope.resource.kind != ReadPermissionOperations.tableResource ||
          grant.scope.schemaVersion != schemaVersions[tableId] ||
          !seenTables.add(tableId) ||
          !requiredByTable.containsKey(tableId) ||
          grant.scope.operations.toSet().difference(requiredByTable[tableId]!).isNotEmpty ||
          requiredByTable[tableId]!.difference(grant.scope.operations.toSet()).isNotEmpty ||
          !grant.expiresAt.isAfter(now)) {
        throw const ModeDenied('Current table authorization is unavailable.');
      }
    }
    if (seenTables.length != requiredByTable.length) {
      throw const ModeDenied('Current table authorization is unavailable.');
    }
    context.checkActive();
  }
}

final class ModeDenied implements Exception {
  const ModeDenied(this.safeMessage);
  final String safeMessage;
  @override
  String toString() => safeMessage;
}
