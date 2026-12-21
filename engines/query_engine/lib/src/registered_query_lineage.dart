import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

typedef ResolveLineageResult = Future<EngineResult<ResultPageLease>> Function(
  QueryResultRef ref,
  OperationContext context,
);

/// Validates exact flattened source lineage and bounded ancestor relationships
/// for result pages. The registry still owns insertion, parent links and revoke.
final class RegisteredQueryLineage {
  const RegisteredQueryLineage();

  Future<List<ResultPageLease>?> resolveParents({
    required ResultPageLease child,
    required OperationContext context,
    required ResolveLineageResult resolveCurrent,
  }) async {
    if (child.intent != ResultReadIntent.query ||
        child.transformPlanIdentity == null ||
        child.parentResults.isEmpty ||
        child.parentResults.length > 256 ||
        child.parentResults.map((ref) => ref.value).toSet().length !=
            child.parentResults.length ||
        child.parentResults.any((ref) => ref.value == child.ref.value))
      return null;
    final parents = <ResultPageLease>[];
    final visited = <String>{};
    final expectedSchemas = <String, ResultSchemaProvenance>{};
    final budget = _AncestryBudget();
    for (final reference in child.parentResults) {
      if (!visited.add(reference.value)) return null;
      final result = await resolveCurrent(reference, context);
      if (result is! EngineSuccess<ResultPageLease>) return null;
      final parent = result.value;
      if ((parent.intent != ResultReadIntent.query &&
              parent.intent != ResultReadIntent.importData) ||
          (parent.intent == ResultReadIntent.importData &&
              (parent.parentResults.isNotEmpty ||
                  parent.queryPlanIdentity != null ||
                  parent.transformPlanIdentity != null)) ||
          parent.projectId != child.projectId ||
          parent.principalId != child.principalId ||
          parent.roleId != child.roleId ||
          parent.modelRevision != child.modelRevision ||
          !parent.expiresAt.isAfter(DateTime.now().toUtc()))
        return null;
      parents.add(parent);
      for (final schema in parent.schemas) {
        final key = _schemaKey(schema);
        final previous = expectedSchemas[key];
        final merged = previous == null
            ? schema
            : mergeSchemaGrants(previous, schema);
        if (merged == null) return null;
        expectedSchemas[key] = merged;
      }
      final depth = await _ancestryDepth(
        parent,
        <String>{},
        0,
        context,
        resolveCurrent,
        budget,
      );
      if (depth == null || depth > 64) return null;
    }
    final actual = <String, ResultSchemaProvenance>{
      for (final schema in child.schemas) _schemaKey(schema): schema,
    };
    if (actual.length != child.schemas.length ||
        actual.length != expectedSchemas.length ||
        !actual.keys.toSet().containsAll(expectedSchemas.keys))
      return null;
    for (final entry in expectedSchemas.entries) {
      final output = actual[entry.key];
      if (output == null || !sameSchema(entry.value, output)) return null;
    }
    return parents;
  }

  bool sameParents(List<ResultPageLease> left, List<ResultPageLease> right) =>
      left.length == right.length &&
      List<bool>.generate(
        left.length,
        (i) => identical(left[i], right[i]),
      ).every((same) => same);

  bool matchesContext(ResultPageLease page, OperationContext context) {
    final sources = page.schemas
        .map((item) => item.generation.sourceId!)
        .toSet();
    return context.projectId == page.projectId &&
        context.principalId == page.principalId &&
        context.roleId == page.roleId &&
        context.modelRevision == page.modelRevision &&
        context.sourceScope.toSet().length == context.sourceScope.length &&
        sources.length == context.sourceScope.length &&
        context.sourceScope.toSet().containsAll(sources);
  }

  /// Restricts a combined operation to the exact sources of a stored input.
  /// The normal result resolver still enforces exact context and current grants.
  OperationContext? scopeForInput(
    ResultPageLease input,
    OperationContext context,
  ) {
    final available = context.sourceScope.toSet();
    final required = input.schemas
        .map((schema) => schema.generation.sourceId)
        .toSet();
    if (required.isEmpty ||
        required.contains(null) ||
        available.length != context.sourceScope.length ||
        !available.containsAll(required))
      return null;
    return OperationContext(
      correlationId: context.correlationId,
      requestId: context.requestId,
      cancellation: context.cancellation,
      deadline: context.deadline,
      projectId: context.projectId,
      principalId: context.principalId,
      roleId: context.roleId,
      sourceScope: List.unmodifiable(
        context.sourceScope.where(required.contains),
      ),
      budget: context.budget,
      modelRevision: context.modelRevision,
    );
  }

  Future<int?> _ancestryDepth(
    ResultPageLease page,
    Set<String> seen,
    int depth,
    OperationContext context,
    ResolveLineageResult resolveCurrent,
    _AncestryBudget budget,
  ) async {
    if (depth > 64 || ++budget.nodes > 4096 || !seen.add(page.ref.value))
      return null;
    var maximum = depth;
    for (final parent in page.parentResults) {
      final childContext = scopeForInput(page, context);
      if (childContext == null) return null;
      final result = await resolveCurrent(parent, childContext);
      if (result is! EngineSuccess<ResultPageLease>) return null;
      final parentDepth = await _ancestryDepth(
        result.value,
        seen,
        depth + 1,
        childContext,
        resolveCurrent,
        budget,
      );
      if (parentDepth == null) return null;
      if (parentDepth > maximum) maximum = parentDepth;
    }
    seen.remove(page.ref.value);
    return maximum;
  }

  String _schemaKey(ResultSchemaProvenance schema) =>
      jsonEncode([schema.generation.sourceId, schema.databaseId]);

  ResultSchemaProvenance? mergeSchemaGrants(
    ResultSchemaProvenance left,
    ResultSchemaProvenance right,
  ) {
    if (!_sameSchemaEvidence(left, right)) return null;
    final grants = <String, PermissionGrantRef>{
      for (final grant in [...left.grants, ...right.grants]) grant.value: grant,
    };
    if (grants.length > 256) return null;
    if (grants.length == left.grants.length) return left;
    return ResultSchemaProvenance(
      session: left.session,
      generation: left.generation,
      databaseId: left.databaseId,
      schemaRevision: left.schemaRevision,
      schemaFingerprint: left.schemaFingerprint,
      privacy: left.privacy,
      grants: grants.values.toList(growable: false),
    );
  }

  bool sameSchema(ResultSchemaProvenance left, ResultSchemaProvenance right) =>
      _sameSchemaEvidence(left, right) &&
      left.grants.length == right.grants.length &&
      left.grants.indexed.every(
        (entry) => entry.$2.value == right.grants[entry.$1].value,
      );

  bool _sameSchemaEvidence(
    ResultSchemaProvenance left,
    ResultSchemaProvenance right,
  ) =>
      left.session.value == right.session.value &&
      left.generation == right.generation &&
      left.databaseId == right.databaseId &&
      left.schemaRevision == right.schemaRevision &&
      left.schemaFingerprint == right.schemaFingerprint &&
      left.privacy.generation == right.privacy.generation &&
      left.privacy.label == right.privacy.label &&
      left.privacy.policyRevision == right.privacy.policyRevision &&
      left.privacy.labelRevision == right.privacy.labelRevision &&
      left.privacy.purposeId == right.privacy.purposeId &&
      left.privacy.audienceId == right.privacy.audienceId &&
      left.privacy.evidenceId == right.privacy.evidenceId;
}

final class _AncestryBudget {
  int nodes = 0;
}

final class ResultRevocationOwners {
  final Map<String, (String, String, String?)> _owners = {};

  void record(String ref, ResultPageLease page) {
    _owners[ref] = (page.projectId, page.principalId, page.roleId);
    while (_owners.length > 4096) {
      _owners.remove(_owners.keys.first);
    }
  }

  bool matches(QueryResultRevocation event, OperationContext context) {
    final owner = _owners[event.ref.value];
    return owner != null &&
        owner.$1 == context.projectId &&
        owner.$2 == context.principalId &&
        owner.$3 == context.roleId;
  }
}
