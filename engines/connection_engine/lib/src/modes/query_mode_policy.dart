import 'package:dashboard_security_engine/security_engine.dart';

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

/// Exact authority bundle for one source participating in a composite query.
/// Each source retains its own session, generation, tables and grant refs.
final class CompositeSourceGrantSet {
  CompositeSourceGrantSet({
    required this.sourceId,
    required this.mode,
    required this.session,
    required this.generation,
    required List<RequiredScope> tableScopes,
    required List<PermissionGrantRef> grants,
  }) : tableScopes = List<RequiredScope>.unmodifiable(tableScopes),
       grants = List<PermissionGrantRef>.unmodifiable(grants);

  final String sourceId;
  final QueryExecutionMode mode;
  final SessionRef session;
  final SourceGenerationStamp generation;
  final List<RequiredScope> tableScopes;
  final List<PermissionGrantRef> grants;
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

  /// Validates each import/direct input under its own live session and grant
  /// set, then requires a trusted current privacy/materialization decision for
  /// the exact same source set. This gate must run before any input read.
  /// Provider folding is deliberately excluded: the composite is local only.
  Future<void> validateCompositeAuthorized({
    required Map<String, CompositeSourceGrantSet> sources,
    required List<SourcePrivacyStamp> privacyEvidence,
    required PermissionAuthorizationPort authorization,
    required SourcePrivacyPolicy privacyPolicy,
    required OperationContext context,
  }) async {
    context.checkActive();
    final requestedSources = Map<String, CompositeSourceGrantSet>.unmodifiable(
      sources,
    );
    final scope = List<String>.unmodifiable(context.sourceScope);
    if (context.projectId == null ||
        context.projectId!.isEmpty ||
        context.principalId == null ||
        context.principalId!.isEmpty ||
        scope.length < 2 ||
        scope.toSet().length != scope.length ||
        requestedSources.length != scope.length ||
        !requestedSources.keys.toSet().containsAll(scope) ||
        requestedSources.keys.any((id) => id.isEmpty) ||
        privacyEvidence.length != scope.length) {
      throw const ModeDenied('Composite authorization scope is unavailable.');
    }

    final stampsBySource = <String, SourcePrivacyStamp>{};
    for (final stamp in privacyEvidence) {
      final id = stamp.generation.sourceId;
      if (id == null || !scope.contains(id) || stampsBySource.containsKey(id)) {
        throw const ModeDenied('Composite privacy evidence is unavailable.');
      }
      stampsBySource[id] = stamp;
    }
    if (stampsBySource.length != scope.length) {
      throw const ModeDenied('Composite privacy evidence is unavailable.');
    }

    for (final sourceId in scope) {
      context.checkActive();
      final input = requestedSources[sourceId];
      final stamp = stampsBySource[sourceId];
      if (input == null ||
          stamp == null ||
          input.sourceId != sourceId ||
          input.mode == QueryExecutionMode.composite ||
          input.generation.sourceId != sourceId ||
          input.generation.projectId != context.projectId ||
          stamp.generation != input.generation ||
          input.tableScopes.isEmpty ||
          input.tableScopes.length != input.grants.length ||
          input.tableScopes.map((scope) => scope.resource.id).toSet().length !=
              input.tableScopes.length ||
          input.tableScopes.any(
            (table) =>
                table.resource.kind != ReadPermissionOperations.tableResource ||
                table.resource.id.isEmpty ||
                table.operations.length != 1 ||
                table.operations.single !=
                    (input.mode == QueryExecutionMode.import
                        ? ReadPermissionOperations.importRead
                        : ReadPermissionOperations.queryRead),
          )) {
        throw const ModeDenied('Composite source authority is unavailable.');
      }

      final expectedByTable = <String, RequiredScope>{
        for (final table in input.tableScopes) table.resource.id: table,
      };
      final seenTables = <String>{};
      final now = DateTime.now().toUtc();
      final sourceContext = OperationContext(
        correlationId: context.correlationId,
        requestId: context.requestId,
        cancellation: context.cancellation,
        deadline: context.deadline,
        projectId: context.projectId,
        principalId: context.principalId,
        roleId: context.roleId,
        sourceScope: <String>[sourceId],
        budget: context.budget,
        modelRevision: context.modelRevision,
      );
      for (final reference in input.grants) {
        sourceContext.checkActive();
        final current = await authorization.resolveCurrentGrant(
          reference,
          sourceContext,
        );
        if (current is! EngineSuccess<PermissionGrantSnapshot>) {
          throw const ModeDenied('Composite source authority is unavailable.');
        }
        final grant = current.value;
        final tableId = grant.scope.resource.id;
        final expected = expectedByTable[tableId];
        if (expected == null ||
            !seenTables.add(tableId) ||
            grant.ref.value != reference.value ||
            grant.session.value != input.session.value ||
            grant.generation != input.generation ||
            grant.principalId != context.principalId ||
            grant.roleId != context.roleId ||
            grant.scope.resource.kind !=
                ReadPermissionOperations.tableResource ||
            grant.scope.schemaVersion != expected.schemaVersion ||
            grant.scope.operations.toSet().length != 1 ||
            grant.scope.operations.single != expected.operations.single ||
            grant.checkedAt.isAfter(now) ||
            !grant.expiresAt.isAfter(now)) {
          throw const ModeDenied('Composite source authority is unavailable.');
        }
      }
      if (seenTables.length != expectedByTable.length) {
        throw const ModeDenied('Composite source authority is unavailable.');
      }
    }

    context.checkActive();
    late final AuthorizedPrivacySet authorized;
    try {
      authorized = await privacyPolicy.authorizeMaterialization(
        List<SourcePrivacyStamp>.unmodifiable(
          scope.map((id) => stampsBySource[id]!),
        ),
        context,
      );
    } on SourcePrivacyPolicyException {
      throw const ModeDenied('Composite materialization is denied.');
    } on Object {
      throw const ModeDenied('Composite materialization is unavailable.');
    }
    context.checkActive();
    if (authorized.projectId != context.projectId ||
        authorized.principalId != context.principalId ||
        authorized.roleId != context.roleId ||
        authorized.sources.length != scope.length ||
        !authorized.sources
            .map((stamp) => stamp.generation.sourceId)
            .toSet()
            .containsAll(scope)) {
      throw const ModeDenied('Composite materialization is denied.');
    }
    // Close the authorization window: a grant may be revoked while the
    // privacy authority is resolving its current labels and publication scope.
    for (final sourceId in scope) {
      context.checkActive();
      final input = requestedSources[sourceId]!;
      final expectedByTable = <String, RequiredScope>{
        for (final table in input.tableScopes) table.resource.id: table,
      };
      final sourceContext = OperationContext(
        correlationId: context.correlationId,
        requestId: context.requestId,
        cancellation: context.cancellation,
        deadline: context.deadline,
        projectId: context.projectId,
        principalId: context.principalId,
        roleId: context.roleId,
        sourceScope: <String>[sourceId],
        budget: context.budget,
        modelRevision: context.modelRevision,
      );
      for (final reference in input.grants) {
        sourceContext.checkActive();
        final current = await authorization.resolveCurrentGrant(
          reference,
          sourceContext,
        );
        if (current is! EngineSuccess<PermissionGrantSnapshot>) {
          throw const ModeDenied('Composite source authority changed.');
        }
        final grant = current.value;
        final expected = expectedByTable[grant.scope.resource.id];
        final now = DateTime.now().toUtc();
        if (expected == null ||
            grant.ref.value != reference.value ||
            grant.session.value != input.session.value ||
            grant.generation != input.generation ||
            grant.principalId != context.principalId ||
            grant.roleId != context.roleId ||
            grant.scope.resource.kind !=
                ReadPermissionOperations.tableResource ||
            grant.scope.schemaVersion != expected.schemaVersion ||
            grant.scope.operations.toSet().length != 1 ||
            grant.scope.operations.length != 1 ||
            grant.scope.operations.single != expected.operations.single ||
            grant.checkedAt.isAfter(now) ||
            !grant.expiresAt.isAfter(now)) {
          throw const ModeDenied('Composite source authority changed.');
        }
      }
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
