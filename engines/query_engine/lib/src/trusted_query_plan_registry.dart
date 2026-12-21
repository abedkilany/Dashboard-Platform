import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';
import 'query_plan_snapshot.dart';
import 'relational_plan_validator.dart';

export 'query_plan_snapshot.dart' show RegisteredQueryPlanBinding;

typedef AuthorizeTrustedQueryPlan = Future<EngineResult<QueryPlan>> Function(
  QueryPlan proposed,
  OperationContext context,
);

/// B01's in-process frame resolver. Its ContractPayload is private to the
/// trusted provider adapter and must not be sent to a native host unchanged.
typedef ResolveProviderExecuteFrame =
    Future<EngineResult<ContractPayload>> Function(
      SessionRef session,
      AuthorizedPlan plan,
      PageRequest page,
      OperationContext context,
    );

final class TrustedQueryPlanRegistry {
  TrustedQueryPlanRegistry({this.authorize, this.maxEntries = 4096}) {
    if (maxEntries < 1)
      throw ArgumentError('Plan registry bound must be positive.');
  }

  final AuthorizeTrustedQueryPlan? authorize;
  final int maxEntries;
  final Random _random = Random.secure();
  final QueryPlanSnapshot _planSnapshot = const QueryPlanSnapshot();
  final QueryPlanBindingChecks _bindingChecks = const QueryPlanBindingChecks();
  final Map<String, RegisteredQueryPlanEntry> _plans = {};

  Future<EngineResult<AuthorizedPlan>> issueBound({
    required QueryPlan proposed,
    required SessionRef session,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required List<TableId> tableIds,
    required PageRequest page,
    required CurrentQueryAuthority authority,
    required CurrentQueryAuthorityResolver authorityResolver,
    required OperationContext context,
    FoldedGroupOverflowGuard? foldedGroupOverflowGuard,
    bool globalAggregate = false,
  }) async {
    try {
      context.checkActive();
      if (tableIds.length != 1 ||
          tableIds.toSet().length != 1 ||
          page.limit < 1 ||
          page.limit > proposed.limit ||
          page.limit > 1000 ||
          page.cursor != null ||
          proposed.sourceScopes.length != 1 ||
          proposed.sourceScopes.single != generation.sourceId ||
          proposed.revision != context.modelRevision ||
          proposed.limit < page.limit ||
          (foldedGroupOverflowGuard != null &&
              (globalAggregate ||
                  proposed.limit != foldedGroupOverflowGuard.sentinelLimit ||
                  _foldedGroupLimit(proposed.ast.fields) !=
                      foldedGroupOverflowGuard.maxGroups ||
                  page.limit != foldedGroupOverflowGuard.sentinelLimit ||
                  foldedGroupOverflowGuard.sentinelLimit > 1000 ||
                  (context.budget != null &&
                      foldedGroupOverflowGuard.sentinelLimit >
                          context.budget!.maxRows))) ||
          (globalAggregate &&
              (foldedGroupOverflowGuard != null ||
                  proposed.limit != 1 ||
                  page.limit != 1 ||
                  !_globalAggregateShape(proposed.ast.fields))) ||
          generation.sourceId != context.sourceScope.single ||
          authority.session.value != session.value ||
          authority.generation != generation ||
          authority.schema.databaseId != databaseId ||
          authority.schema.schemaVersion != 2 ||
          authority.schema.visibility == SchemaVisibility.unknown ||
          authority.schema.nextCursor != null ||
          authority.schema.tables.length != 1 ||
          authority.schema.tables.single.id != tableIds.single ||
          proposed.projection.isEmpty ||
          proposed.projection.toSet().length != proposed.projection.length ||
          ((foldedGroupOverflowGuard == null && !globalAggregate) &&
              proposed.projection.any(
                (id) => !authority.schema.tables.single.columns.any(
                  (column) => column.id == id,
                ),
              )) ||
          authority.grants.length != 3 ||
          !_singleTableSafeRead(
            proposed,
            tableIds.single,
            allowAggregate: foldedGroupOverflowGuard != null || globalAggregate,
          ) ||
          ((foldedGroupOverflowGuard != null || globalAggregate) &&
              !_validateFoldedPlanAgainstAuthority(
                proposed,
                authority,
                tableIds.single,
              ))) {
        return _denied('query.plan_binding_denied');
      }
      final issued = await issue(proposed, context);
      if (issued is! EngineSuccess<AuthorizedPlan>) return issued;
      final scopes = _bindingChecks.queryReadScopes(
        generation,
        databaseId,
        tableIds,
      );
      final current = await authorityResolver.authorizeAndResolve(
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableIds: tableIds,
        scopes: scopes,
        expectedGrants: authority.grants,
        context: context,
      );
      context.checkActive();
      final key = _authorizationRef(issued.value);
      if (key == null) return _denied('query.plan_reference_unavailable');
      final stored = _plans[key];
      if (current is! EngineSuccess<CurrentQueryAuthority> ||
          stored == null ||
          !_planSnapshot.same(stored.plan, proposed) ||
          !_singleTableSafeRead(
            stored.plan,
            tableIds.single,
            allowAggregate: foldedGroupOverflowGuard != null || globalAggregate,
          ) ||
          stored.plan.limit < page.limit ||
          !_bindingChecks.sameAuthority(authority, current.value) ||
          !_bindingChecks.sameStrings(
            stored.sourceScope,
            context.sourceScope,
          ) ||
          !identical(_plans[key], stored)) {
        _plans.remove(key);
        return _denied('query.plan_authority_unavailable');
      }
      _plans[key] = stored.copyWith(
        binding: RegisteredQueryPlanBinding(
          plan: stored.plan,
          session: session,
          generation: generation,
          databaseId: databaseId,
          tableIds: tableIds,
          page: page,
          authority: current.value,
          planIdentity: stored.planIdentity,
          foldedGroupOverflowGuard: foldedGroupOverflowGuard,
        ),
      );
      return issued;
    } on Object {
      return _denied('query.plan_binding_denied');
    }
  }

  bool _singleTableSafeRead(
    QueryPlan plan,
    String tableId, {
    required bool allowAggregate,
  }) {
    if (!allowAggregate)
      return _bindingChecks.singleTableScanProject(plan, tableId);
    bool visit(Object? node, {bool aggregateSeen = false}) {
      if (node is! Map<String, Object?>) return false;
      final op = node['op'];
      if (op == 'scan') {
        return node.length == 2 && node['tableId'] == tableId;
      }
      if (op == 'project') {
        if (node.length != 3 || node['columns'] is! List) return false;
        final cols = (node['columns'] as List).whereType<String>().toList();
        return cols.length == (node['columns'] as List).length &&
            cols.isNotEmpty &&
            cols.toSet().length == cols.length &&
            (node['input'] is Map<String, Object?>) &&
            visit(node['input'], aggregateSeen: aggregateSeen);
      }
      if (op == 'filter') {
        return node.length == 3 &&
            node['input'] is Map<String, Object?> &&
            node['predicate'] is Map<String, Object?> &&
            !aggregateSeen &&
            !_containsAggregateNode(node['input']) &&
            visit(node['input'], aggregateSeen: false);
      }
      if (op == 'aggregate') {
        return allowAggregate &&
            !aggregateSeen &&
            (node.length == 4 || node.length == 5) &&
            node['groups'] is List<String> &&
            node['measures'] is List &&
            (node['measures'] as List).isNotEmpty &&
            node['input'] is Map<String, Object?> &&
            visit(node['input'], aggregateSeen: true);
      }
      return false;
    }

    final root = plan.ast.fields;
    if (!visit(root) ||
        plan.sourceScopes.length != 1 ||
        plan.projection.isEmpty ||
        plan.projection.toSet().length != plan.projection.length) {
      return false;
    }
    // The root projection is checked against the normalized aggregate output
    // by RelationalPlanValidator at frame construction; here it must still be
    // the exact declared result projection.
    if (root['op'] == 'project') {
      final cols = (root['columns'] as List).whereType<String>().toList();
      return _bindingChecks.sameStrings(cols, plan.projection);
    }
    return root['op'] == 'aggregate';
  }

  bool _globalAggregateShape(Map<String, Object?> node) {
    final rootOp = node['op'];
    Map<String, Object?>? aggregate;
    if (rootOp == 'aggregate') {
      aggregate = node;
    } else if (rootOp == 'project' && node['input'] is Map<String, Object?>) {
      final input = node['input'] as Map<String, Object?>;
      if (input['op'] == 'aggregate') aggregate = input;
    }
    return aggregate != null &&
        aggregate['groups'] is List<String> &&
        (aggregate['groups'] as List<String>).isEmpty &&
        !aggregate.containsKey('maxGroups') &&
        !_containsAggregateNode(aggregate['input']);
  }

  bool _containsAggregateNode(Object? node) {
    if (node is! Map<String, Object?>) return false;
    return node['op'] == 'aggregate' || _containsAggregateNode(node['input']);
  }

  bool _validateFoldedPlanAgainstAuthority(
    QueryPlan plan,
    CurrentQueryAuthority authority,
    String tableId,
  ) {
    try {
      final table = authority.schema.tables
          .where((candidate) => candidate.id == tableId)
          .single;
      final schema = QuerySchemaSnapshot(
        sourceId: authority.schema.sourceId,
        revision: authority.schema.revision,
        modelRevision: plan.revision,
        fingerprint: authority.schema.fingerprint,
        tables: <String, String>{table.id: table.physicalName},
        columnTypes: <String, String>{
          for (final column in table.columns) column.id: column.logicalType,
        },
        columnTables: <String, String>{
          for (final column in table.columns) column.id: table.id,
        },
        physicalTables: <String, String>{table.id: table.physicalName},
        physicalColumns: <String, String>{
          for (final column in table.columns) column.id: column.physicalName,
        },
      );
      const RelationalPlanValidator().validateV2(plan, schema);
      if (!_safeFoldAggregates(plan.ast.fields, schema.columnTypes)) {
        return false;
      }
      return true;
    } on Object {
      return false;
    }
  }

  bool _safeFoldAggregates(
    Map<String, Object?> node,
    Map<String, String> columnTypes,
  ) {
    final op = node['op'];
    if (op == 'scan') return true;
    final input = node['input'];
    if (input is! Map<String, Object?> ||
        !_safeFoldAggregates(input, columnTypes)) {
      return false;
    }
    if (op != 'aggregate') return true;
    final groups = node['groups'];
    final measures = node['measures'];
    if (groups is! List<String> || measures is! List) return false;
    // Integer key equality is provider independent for this contract. Other
    // logical types can carry collation or normalization differences.
    if (groups.any((id) => columnTypes[id] != 'integer')) return false;
    for (final raw in measures) {
      if (raw is! Map<String, Object?>) return false;
      final fn = raw['fn'];
      if (fn == 'countRows') continue;
      final id = raw['columnId'];
      if (id is! String) return false;
      if (fn == 'count') continue;
      if ((fn == 'min' || fn == 'max') && columnTypes[id] == 'integer') {
        continue;
      }
      // SUM is excluded until SchemaSnapshot carries provider integer width
      // and the executor can prove AdvancedValueSemantics overflow parity.
      return false;
    }
    return true;
  }

  int? _foldedGroupLimit(Map<String, Object?> node) {
    final value = node['maxGroups'];
    final input = node['input'];
    final child = input is Map<String, Object?>
        ? _foldedGroupLimit(input)
        : null;
    if (value == null) return child;
    if (value is! int || child != null) return null;
    return value;
  }

  Future<EngineResult<void>> resolveCurrentIdentity({
    required QueryPlanIdentity identity,
    required ResultPageLease page,
    required OperationContext context,
    required CurrentQueryAuthorityResolver authorityResolver,
  }) async {
    context.checkActive();
    final match = _plans.entries
        .where((entry) => entry.value.planIdentity == identity.planId)
        .toList();
    if (match.length != 1) return _denied('query.plan_identity_unavailable');
    final stored = match.single.value;
    final binding = stored.binding;
    if (binding == null ||
        binding.plan.revision != identity.revision ||
        binding.authority.schema.fingerprint != identity.schemaFingerprint ||
        !_bindingChecks.matchesResultLease(page, identity, binding, context)) {
      return _denied('query.plan_identity_unavailable');
    }
    final authorized = AuthorizedPlan(
      schemaVersion: 2,
      fields: {'authorizationRef': match.single.key},
    );
    final resolved = await resolveCurrent(authorized, context);
    if (resolved is! EngineSuccess<QueryPlan> ||
        !identical(_plans[match.single.key], stored)) {
      return _denied('query.plan_identity_unavailable');
    }
    final current = await authorityResolver.authorizeAndResolve(
      session: binding.session,
      generation: binding.generation,
      databaseId: binding.databaseId,
      tableIds: binding.tableIds,
      scopes: _bindingChecks.queryReadScopes(
        binding.generation,
        binding.databaseId,
        binding.tableIds,
      ),
      expectedGrants: binding.authority.grants,
      context: context,
    );
    context.checkActive();
    if (!identical(_plans[match.single.key], stored) ||
        current is! EngineSuccess<CurrentQueryAuthority> ||
        !_bindingChecks.sameAuthority(binding.authority, current.value)) {
      return _denied('query.plan_identity_unavailable');
    }
    return const EngineResult.success(null);
  }

  bool hasPlanIdentity(QueryPlanIdentity identity) =>
      _plans.values
          .where((entry) => entry.planIdentity == identity.planId)
          .length ==
      1;

  Future<EngineResult<RegisteredQueryPlanBinding>> resolveExecutionBinding({
    required AuthorizedPlan authorized,
    required CurrentQueryAuthorityResolver authorityResolver,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      final key = _authorizationRef(authorized);
      final stored = key == null ? null : _plans[key];
      final binding = stored?.binding;
      if (key == null ||
          stored == null ||
          binding == null ||
          binding.intent != RegisteredQueryPlanIntent.query ||
          !_bindingChecks.matchesPlanContext(
            projectId: stored.projectId,
            principalId: stored.principalId,
            roleId: stored.roleId,
            modelRevision: stored.modelRevision,
            sourceScope: stored.sourceScope,
            context: context,
          ) ||
          !stored.expiresAt.isAfter(DateTime.now().toUtc())) {
        return _denied('query.execution_binding_unavailable');
      }
      final current = await authorityResolver.authorizeAndResolve(
        session: binding.session,
        generation: binding.generation,
        databaseId: binding.databaseId,
        tableIds: binding.tableIds,
        scopes: _bindingChecks.queryReadScopes(
          binding.generation,
          binding.databaseId,
          binding.tableIds,
        ),
        expectedGrants: binding.authority.grants,
        context: context,
      );
      context.checkActive();
      if (!identical(_plans[key], stored) ||
          current is! EngineSuccess<CurrentQueryAuthority> ||
          !_bindingChecks.sameAuthority(binding.authority, current.value) ||
          !_bindingChecks.matchesPlanContext(
            projectId: stored.projectId,
            principalId: stored.principalId,
            roleId: stored.roleId,
            modelRevision: stored.modelRevision,
            sourceScope: stored.sourceScope,
            context: context,
          )) {
        return _denied('query.current_authority_unavailable');
      }
      return EngineResult.success(binding);
    } on Object {
      return _denied('query.execution_binding_unavailable');
    }
  }

  Future<EngineResult<AuthorizedPlan>> issue(
    QueryPlan proposed,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final project = context.projectId;
      final principal = context.principalId;
      final role = context.roleId;
      final modelRevision = context.modelRevision;
      if (project == null ||
          principal == null ||
          modelRevision == null ||
          context.sourceScope.toSet().length != context.sourceScope.length) {
        return _denied('query.plan_context_unavailable');
      }
      final initialScope = List<String>.unmodifiable(context.sourceScope);
      final authority = authorize;
      if (authority == null) return _denied('query.plan_authority_unavailable');
      final result = await authority(proposed, context);
      if (result is! EngineSuccess<QueryPlan>) {
        return _denied('query.plan_authorization_denied');
      }
      context.checkActive();
      if (!_bindingChecks.sameStrings(initialScope, context.sourceScope) ||
          context.projectId != project ||
          context.principalId != principal ||
          context.roleId != role ||
          context.modelRevision != modelRevision) {
        return _denied('query.plan_context_changed');
      }
      final canonicalPlan = _planSnapshot.freeze(result.value);
      if (!_bindingChecks.planInScope(
            canonicalPlan,
            initialScope,
            principal,
            role,
          ) ||
          canonicalPlan.revision != modelRevision) {
        return _denied('query.plan_scope_mismatch');
      }
      _evictExpired(DateTime.now().toUtc());
      if (_plans.length >= maxEntries)
        return _denied('query.plan_registry_capacity');
      final lifetimeEnd = DateTime.now().toUtc().add(
        const Duration(minutes: 5),
      );
      final expiresAt = lifetimeEnd.isBefore(context.deadlineUtc)
          ? lifetimeEnd
          : context.deadlineUtc;
      if (!expiresAt.isAfter(DateTime.now().toUtc())) {
        return _denied('query.plan_expired');
      }
      final key = _newKey();
      _plans[key] = RegisteredQueryPlanEntry(
        plan: canonicalPlan,
        planIdentity: _newKey(),
        projectId: project,
        principalId: principal,
        roleId: role,
        modelRevision: modelRevision,
        sourceScope: initialScope,
        expiresAt: expiresAt,
      );
      return EngineResult.success(
        AuthorizedPlan(schemaVersion: 2, fields: {'authorizationRef': key}),
      );
    } on Object {
      return _denied('query.plan_authorization_denied');
    }
  }

  Future<EngineResult<QueryPlan>> resolveCurrent(
    AuthorizedPlan authorized,
    OperationContext context,
  ) async {
    context.checkActive();
    final key = _authorizationRef(authorized);
    if (key == null) return _denied('query.plan_reference_unavailable');
    final stored = _plans[key];
    if (stored == null ||
        !_bindingChecks.matchesPlanContext(
          projectId: stored.projectId,
          principalId: stored.principalId,
          roleId: stored.roleId,
          modelRevision: stored.modelRevision,
          sourceScope: stored.sourceScope,
          context: context,
        ) ||
        !stored.expiresAt.isAfter(DateTime.now().toUtc())) {
      return _denied('query.plan_reference_unavailable');
    }
    final initialScope = List<String>.unmodifiable(context.sourceScope);
    final initialProject = context.projectId;
    final initialPrincipal = context.principalId;
    final initialRole = context.roleId;
    final initialModelRevision = context.modelRevision;
    final authority = authorize;
    if (authority == null) return _denied('query.plan_authority_unavailable');
    final current = await authority(stored.plan, context);
    if (!identical(_plans[key], stored)) {
      return _denied('query.plan_reference_unavailable');
    }
    context.checkActive();
    if (!_bindingChecks.sameStrings(initialScope, context.sourceScope) ||
        context.projectId != initialProject ||
        context.principalId != initialPrincipal ||
        context.roleId != initialRole ||
        context.modelRevision != initialModelRevision) {
      return _denied('query.plan_context_changed');
    }
    if (current is! EngineSuccess<QueryPlan> ||
        !_planSnapshot.same(stored.plan, current.value) ||
        !_bindingChecks.planInScope(
          current.value,
          stored.sourceScope,
          stored.principalId,
          stored.roleId,
        ) ||
        current.value.revision != stored.modelRevision) {
      _plans.remove(key);
      return _denied('query.plan_authorization_denied');
    }
    context.checkActive();
    if (!stored.expiresAt.isAfter(DateTime.now().toUtc()) ||
        !identical(_plans[key], stored)) {
      return _denied('query.plan_reference_unavailable');
    }
    return EngineResult.success(stored.plan);
  }

  Future<EngineResult<void>> revoke(
    AuthorizedPlan authorized,
    OperationContext context,
  ) async {
    final key = _authorizationRef(authorized);
    final stored = key == null ? null : _plans[key];
    if (key == null ||
        stored == null ||
        !_bindingChecks.matchesPlanContext(
          projectId: stored.projectId,
          principalId: stored.principalId,
          roleId: stored.roleId,
          modelRevision: stored.modelRevision,
          sourceScope: stored.sourceScope,
          context: context,
        )) {
      return _denied('query.plan_reference_unavailable');
    }
    _plans.remove(key);
    return const EngineResult.success(null);
  }

  /// Revokes every provider binding tied to one invalidated SQL session.
  int invalidateSession(SessionRef session, SourceGenerationStamp generation) {
    final keys = _plans.entries
        .where((entry) {
          final binding = entry.value.binding;
          return binding != null &&
              binding.session.value == session.value &&
              binding.generation == generation;
        })
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final key in keys) {
      _plans.remove(key);
    }
    return keys.length;
  }

  String? _authorizationRef(AuthorizedPlan authorized) {
    if (authorized.schemaVersion != 2 || authorized.fields.length != 1)
      return null;
    final value = authorized.fields['authorizationRef'];
    if (value is! String ||
        value.length != 43 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value))
      return null;
    return value;
  }

  void _evictExpired(DateTime now) =>
      _plans.removeWhere((_, entry) => !entry.expiresAt.isAfter(now));

  String _newKey() =>
      base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(
      code: code,
      message: 'Current query plan authority is unavailable.',
    ),
  );
}
