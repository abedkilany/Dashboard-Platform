import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Execution mode is explicit so import and live query cannot share policy by
/// accident. Composite mode is a coordinator over separately authorized sources.
enum QueryExecutionMode { import, directQuery, composite }

final class ModeRequest {
  const ModeRequest({
    required this.mode,
    required this.readOnly,
    required this.grantActive,
    required this.generationCurrent,
    required this.privacyApproved,
    required this.sourceCount,
  });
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
    final sourceScope = List<String>.unmodifiable(context.sourceScope);
    final requestedScopes = List<RequiredScope>.unmodifiable(tableScopes);
    final grantReferences = List<PermissionGrantRef>.unmodifiable(grants);
    const allowedOperations = <String>{
      ReadPermissionOperations.previewRead,
      ReadPermissionOperations.queryRead,
      ReadPermissionOperations.importRead,
    };
    if (context.projectId == null ||
        context.projectId!.isEmpty ||
        context.principalId == null ||
        context.principalId!.isEmpty ||
        sourceScope.length != 1 ||
        requestedScopes.isEmpty ||
        grantReferences.length != requestedScopes.length ||
        requestedScopes.any(
          (scope) =>
              scope.resource.kind != ReadPermissionOperations.tableResource ||
              scope.resource.id.isEmpty ||
              scope.operations.length != 1 ||
              scope.operations.any(
                (operation) => !allowedOperations.contains(operation),
              ),
        ) ||
        requestedScopes.map((scope) => scope.resource.id).toSet().length !=
            requestedScopes.length) {
      throw const ModeDenied('Exact table authorization is unavailable.');
    }
    if (requestedScopes.any((scope) {
      final operation = scope.operations.single;
      return mode == QueryExecutionMode.import
          ? operation != ReadPermissionOperations.importRead
          : operation != ReadPermissionOperations.queryRead &&
                operation != ReadPermissionOperations.previewRead;
    })) {
      throw const ModeDenied('The requested execution mode is not authorized.');
    }

    final requiredByTable = {
      for (final scope in requestedScopes)
        scope.resource.id: scope.operations.toSet(),
    };
    final schemaVersions = {
      for (final scope in requestedScopes)
        scope.resource.id: scope.schemaVersion,
    };
    final seenTables = <String>{};
    SourceGenerationStamp? currentGeneration;
    final now = DateTime.now().toUtc();
    for (final reference in grantReferences) {
      context.checkActive();
      final result = await authorization.resolveCurrentGrant(
        reference,
        context,
      );
      if (result is! EngineSuccess<PermissionGrantSnapshot>) {
        throw const ModeDenied('Current table authorization is unavailable.');
      }
      final grant = result.value;
      final tableId = grant.scope.resource.id;
      final sourceId = grant.generation.sourceId;
      currentGeneration ??= grant.generation;
      if (grant.ref.value != reference.value ||
          grant.session.value != session.value ||
          grant.generation != currentGeneration ||
          sourceId == null ||
          !sourceScope.contains(sourceId) ||
          grant.generation.projectId != context.projectId ||
          grant.principalId != context.principalId ||
          grant.roleId != context.roleId ||
          grant.scope.resource.kind != ReadPermissionOperations.tableResource ||
          grant.scope.schemaVersion != schemaVersions[tableId] ||
          !seenTables.add(tableId) ||
          !requiredByTable.containsKey(tableId) ||
          grant.scope.operations
              .toSet()
              .difference(requiredByTable[tableId]!)
              .isNotEmpty ||
          requiredByTable[tableId]!
              .difference(grant.scope.operations.toSet())
              .isNotEmpty ||
          grant.checkedAt.isAfter(now) ||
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
