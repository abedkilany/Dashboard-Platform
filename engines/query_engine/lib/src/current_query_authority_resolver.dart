import 'package:dashboard_contracts/dashboard_contracts.dart';

typedef ResolveCurrentSourceGeneration =
    Future<EngineResult<SourceGenerationStamp>> Function(
      SessionRef session,
      OperationContext context,
    );

typedef ResolveCurrentSourceSchema =
    Future<EngineResult<SchemaSnapshot>> Function(
      SessionRef session,
      SourceGenerationStamp generation,
      DatabaseId databaseId,
      List<TableId> tableIds,
      OperationContext context,
    );

typedef ResolvePrivacyForCurrentQuery =
    Future<EngineResult<SourcePrivacyStamp>> Function(
      SourceGenerationStamp generation,
      OperationContext context,
    );

final class CurrentQueryAuthority {
  CurrentQueryAuthority({
    required this.session,
    required this.generation,
    required this.schema,
    required List<PermissionGrantSnapshot> grants,
    required this.privacy,
  }) : grants = List<PermissionGrantSnapshot>.unmodifiable(grants);

  final SessionRef session;
  final SourceGenerationStamp generation;
  final SchemaSnapshot schema;
  final List<PermissionGrantSnapshot> grants;
  final SourcePrivacyStamp privacy;
}

/// Re-resolves every authority component around schema I/O. All resolver
/// callbacks must be backed by authoritative stores; DTO shape alone is never
/// treated as permission.
final class CurrentQueryAuthorityResolver {
  const CurrentQueryAuthorityResolver({
    required this.resolveGeneration,
    required this.resolveSchema,
    required this.authorization,
    required this.resolvePrivacy,
  });

  final ResolveCurrentSourceGeneration resolveGeneration;
  final ResolveCurrentSourceSchema resolveSchema;
  final PermissionAuthorizationPort authorization;
  final ResolvePrivacyForCurrentQuery resolvePrivacy;

  Future<EngineResult<CurrentQueryAuthority>> authorizeAndResolve({
    required SessionRef session,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required List<TableId> tableIds,
    required List<RequiredScope> scopes,
    required OperationContext context,
    List<PermissionGrantSnapshot>? expectedGrants,
  }) async {
    try {
      context.checkActive();
      _validateRequest(
        session,
        generation,
        databaseId,
        tableIds,
        scopes,
        context,
      );

      final before = await _checkGeneration(session, generation, context);
      if (before is! EngineSuccess<SourceGenerationStamp>) {
        return _denied('query.current_authority_unavailable');
      }
      final privacyBefore = await _checkPrivacy(generation, context);
      if (privacyBefore is! EngineSuccess<SourcePrivacyStamp>) {
        return _denied('query.current_authority_unavailable');
      }
      final initialGrants = await _authorizeAndResolveGrants(
        session,
        generation,
        scopes,
        context,
        references: expectedGrants?.map((grant) => grant.ref).toList(),
      );
      if (initialGrants == null ||
          (expectedGrants != null &&
              !_sameGrants(expectedGrants, initialGrants))) {
        return _denied('query.current_authority_unavailable');
      }

      // The schema callback is a trusted, bounded selected-subset resolver.
      // Reject paging/incomplete or broadened snapshots instead of treating
      // them as complete authority.
      context.checkActive();
      final schemaResult = await resolveSchema(
        session,
        generation,
        databaseId,
        List<TableId>.unmodifiable(tableIds),
        context,
      );
      context.checkActive();
      if (schemaResult is! EngineSuccess<SchemaSnapshot> ||
          !_validSchema(schemaResult.value, generation, databaseId, tableIds)) {
        return _denied('query.current_authority_unavailable');
      }

      final currentGeneration = await _checkGeneration(
        session,
        generation,
        context,
      );
      if (currentGeneration is! EngineSuccess<SourceGenerationStamp>) {
        return _denied('query.current_authority_unavailable');
      }
      final currentPrivacy = await _checkPrivacy(generation, context);
      if (currentPrivacy is! EngineSuccess<SourcePrivacyStamp> ||
          !_samePrivacy(privacyBefore.value, currentPrivacy.value)) {
        return _denied('query.current_authority_unavailable');
      }
      final currentGrants = await _authorizeAndResolveGrants(
        session,
        generation,
        scopes,
        context,
        references: initialGrants.map((grant) => grant.ref).toList(),
      );
      if (currentGrants == null || !_sameGrants(initialGrants, currentGrants)) {
        return _denied('query.current_authority_unavailable');
      }
      final finalGeneration = await _checkGeneration(
        session,
        generation,
        context,
      );
      if (finalGeneration is! EngineSuccess<SourceGenerationStamp>) {
        return _denied('query.current_authority_unavailable');
      }
      final finalPrivacy = await _checkPrivacy(generation, context);
      if (finalPrivacy is! EngineSuccess<SourcePrivacyStamp> ||
          !_samePrivacy(currentPrivacy.value, finalPrivacy.value)) {
        return _denied('query.current_authority_unavailable');
      }
      context.checkActive();
      return EngineResult.success(
        CurrentQueryAuthority(
          session: session,
          generation: generation,
          schema: schemaResult.value,
          grants: currentGrants,
          privacy: finalPrivacy.value,
        ),
      );
    } on Object {
      return _denied('query.current_authority_unavailable');
    }
  }

  Future<EngineResult<SourceGenerationStamp>> _checkGeneration(
    SessionRef session,
    SourceGenerationStamp expected,
    OperationContext context,
  ) async {
    context.checkActive();
    final result = await resolveGeneration(session, context);
    context.checkActive();
    if (result is! EngineSuccess<SourceGenerationStamp> ||
        result.value != expected ||
        expected.projectId != context.projectId ||
        expected.sourceId == null ||
        !context.sourceScope.contains(expected.sourceId)) {
      return _denied('query.current_authority_unavailable');
    }
    return result;
  }

  Future<EngineResult<SourcePrivacyStamp>> _checkPrivacy(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    context.checkActive();
    final result = await resolvePrivacy(generation, context);
    context.checkActive();
    if (result is! EngineSuccess<SourcePrivacyStamp> ||
        result.value.generation != generation ||
        result.value.purposeId.isEmpty ||
        result.value.audienceId.isEmpty ||
        result.value.label == SourcePrivacyLabel.unknown) {
      return _denied('query.current_authority_unavailable');
    }
    return result;
  }

  Future<List<PermissionGrantSnapshot>?> _authorizeAndResolveGrants(
    SessionRef session,
    SourceGenerationStamp generation,
    List<RequiredScope> scopes,
    OperationContext context, {
    List<PermissionGrantRef>? references,
  }) async {
    if (references != null && references.length != scopes.length) return null;
    final snapshots = <PermissionGrantSnapshot>[];
    for (var index = 0; index < scopes.length; index++) {
      final scope = scopes[index];
      context.checkActive();
      PermissionGrantRef? reference = references?[index];
      if (reference == null) {
        final authorized = await authorization.authorizeRead(
          session,
          scope,
          context,
        );
        context.checkActive();
        if (authorized is! EngineSuccess<PermissionGrantRef>) return null;
        reference = authorized.value;
      }
      final current = await authorization.resolveCurrentGrant(
        reference,
        context,
      );
      context.checkActive();
      if (current is! EngineSuccess<PermissionGrantSnapshot> ||
          !_grantMatches(
            current.value,
            reference,
            session,
            generation,
            scope,
            context,
          )) {
        return null;
      }
      snapshots.add(current.value);
    }
    return snapshots;
  }

  bool _grantMatches(
    PermissionGrantSnapshot grant,
    PermissionGrantRef ref,
    SessionRef session,
    SourceGenerationStamp generation,
    RequiredScope required,
    OperationContext context,
  ) =>
      grant.ref.value == ref.value &&
      grant.session.value == session.value &&
      grant.generation == generation &&
      grant.principalId == context.principalId &&
      grant.roleId == context.roleId &&
      grant.scope.resource.kind == required.resource.kind &&
      grant.scope.resource.id == required.resource.id &&
      required.operations.every(grant.scope.operations.contains) &&
      grant.expiresAt.isAfter(DateTime.now().toUtc());

  bool _validSchema(
    SchemaSnapshot schema,
    SourceGenerationStamp generation,
    DatabaseId databaseId,
    List<TableId> tableIds,
  ) {
    final ids = schema.tables.map((table) => table.id).toList();
    return schema.sourceId == generation.sourceId &&
        schema.databaseId == databaseId &&
        schema.schemaVersion == 2 &&
        schema.revision > 0 &&
        schema.fingerprint.isNotEmpty &&
        schema.visibility != SchemaVisibility.unknown &&
        schema.nextCursor == null &&
        ids.length == tableIds.length &&
        ids.toSet().length == ids.length &&
        ids.toSet().containsAll(tableIds);
  }

  bool _sameGrants(
    List<PermissionGrantSnapshot> a,
    List<PermissionGrantSnapshot> b,
  ) =>
      a.length == b.length &&
      List.generate(
        a.length,
        (i) =>
            a[i].ref.value == b[i].ref.value &&
            a[i].grantRevision == b[i].grantRevision &&
            a[i].policyRevision == b[i].policyRevision &&
            a[i].expiresAt == b[i].expiresAt,
      ).every((same) => same);

  bool _samePrivacy(SourcePrivacyStamp a, SourcePrivacyStamp b) =>
      a.generation == b.generation &&
      a.label == b.label &&
      a.policyRevision == b.policyRevision &&
      a.labelRevision == b.labelRevision &&
      a.purposeId == b.purposeId &&
      a.audienceId == b.audienceId &&
      a.evidenceId == b.evidenceId;

  void _validateRequest(
    SessionRef session,
    SourceGenerationStamp generation,
    DatabaseId databaseId,
    List<TableId> tableIds,
    List<RequiredScope> scopes,
    OperationContext context,
  ) {
    validateResolvedGeneration(generation);
    if (session.value.isEmpty ||
        databaseId.isEmpty ||
        tableIds.isEmpty ||
        tableIds.length > 256 ||
        tableIds.any((id) => id.isEmpty) ||
        tableIds.toSet().length != tableIds.length ||
        scopes.isEmpty ||
        scopes.length > 16 ||
        context.projectId == null ||
        context.principalId == null ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != generation.sourceId ||
        generation.projectId != context.projectId) {
      throw ArgumentError('Invalid current query authority request.');
    }
    final scopedTables = <String>{};
    var sourceCatalog = false;
    var databaseCatalog = false;
    String? tableOperation;
    for (final scope in scopes) {
      if (scope.operations.length != 1) {
        throw ArgumentError('Permission scope must name one operation.');
      }
      final operation = scope.operations.single;
      switch (scope.resource.kind) {
        case ReadPermissionOperations.sourceResource:
          if (sourceCatalog ||
              scope.resource.id != generation.sourceId ||
              operation != ReadPermissionOperations.catalogRead) {
            throw ArgumentError('Invalid source permission scope.');
          }
          sourceCatalog = true;
        case ReadPermissionOperations.databaseResource:
          if (databaseCatalog ||
              scope.resource.id != databaseId ||
              operation != ReadPermissionOperations.catalogRead) {
            throw ArgumentError('Invalid database permission scope.');
          }
          databaseCatalog = true;
        case ReadPermissionOperations.tableResource:
          if (!tableIds.contains(scope.resource.id) ||
              !const {
                ReadPermissionOperations.previewRead,
                ReadPermissionOperations.queryRead,
                ReadPermissionOperations.importRead,
              }.contains(operation) ||
              (tableOperation != null && tableOperation != operation) ||
              !scopedTables.add(scope.resource.id)) {
            throw ArgumentError('Invalid table permission scope.');
          }
          tableOperation = operation;
        default:
          throw ArgumentError('Invalid permission resource kind.');
      }
    }
    if (!sourceCatalog ||
        !databaseCatalog ||
        scopedTables.length != tableIds.length ||
        scopes.length != tableIds.length + 2) {
      throw ArgumentError(
        'Permission scopes do not exactly cover the request.',
      );
    }
  }

  static EngineFailed<T> _denied<T>(String code) => EngineFailed<T>(
    EngineFailure(
      code: code,
      message: 'Current query authority is unavailable.',
    ),
  );
}
