import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'relational_plan_validator.dart';
import 'query_plan_snapshot.dart';
import 'trusted_query_plan_registry.dart';

const int maxProviderExecuteFrameBytes = 1024 * 1024;

typedef ResolveRegisteredQueryExecution = Future<
  EngineResult<RegisteredQueryPlanBinding>
> Function(AuthorizedPlan authorized, OperationContext context);

/// B01 adapter that resolves an opaque registry plan into one strict,
/// single-source provider request. It never accepts SQL, wire AST or grant
/// claims from the caller.
final class ProviderExecuteFrameBinder {
  const ProviderExecuteFrameBinder({
    required this.resolveBinding,
  });

  final ResolveRegisteredQueryExecution resolveBinding;

  Future<EngineResult<ContractPayload>> resolveFrame(
    SessionRef session,
    AuthorizedPlan authorized,
    PageRequest page,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      if (!_validPage(page) || !_validRequestId(context.requestId)) {
        return _denied('execute.request_invalid');
      }
      final bindingResult = await resolveBinding(
        authorized,
        context,
      );
      context.checkActive();
      if (bindingResult is! EngineSuccess<RegisteredQueryPlanBinding>) {
        return _denied('execute.binding_unavailable');
      }
      final binding = bindingResult.value;
      if (binding.session.value != session.value ||
          binding.page.limit != page.limit || binding.page.cursor != null ||
          (binding.intent == RegisteredQueryPlanIntent.preview &&
              page.cursor != null) ||
          binding.tableIds.length != 1 ||
          binding.generation.sourceId == null ||
          binding.plan.sourceScopes.length != 1 ||
          binding.plan.sourceScopes.single != binding.generation.sourceId ||
          context.sourceScope.length != 1 ||
          context.sourceScope.single != binding.generation.sourceId ||
          binding.plan.revision != context.modelRevision ||
          binding.authority.session.value != session.value ||
          binding.authority.generation != binding.generation) {
        return _denied('execute.binding_mismatch');
      }
      if (_authorizationRef(authorized) == null ||
          !_validPlanIdentity(binding.planIdentity)) {
        return _denied('execute.binding_unavailable');
      }

      final schema = _querySchema(binding);
      final checked = const RelationalPlanValidator().validateV2(binding.plan, schema);
      if (checked.astSchemaVersion != 2 || checked.sourceId != schema.sourceId ||
          checked.schemaRevision != schema.revision ||
          checked.schemaFingerprint != schema.fingerprint ||
          checked.root['op'] == 'join' || checked.limit < page.limit ||
          checked.limit < 1 || checked.limit > 1000 ||
          checked.projection.isEmpty) {
        return _denied('execute.plan_invalid');
      }
      final preview = binding.intent == RegisteredQueryPlanIntent.preview;
      if (preview &&
          (page.cursor != null || page.limit != binding.plan.limit ||
              binding.plan.parameterValues.isNotEmpty ||
              binding.plan.filters.isNotEmpty ||
              binding.plan.aggregates.isNotEmpty ||
              binding.plan.order.isNotEmpty ||
              checked.parameters.isNotEmpty || checked.order.isNotEmpty ||
              checked.root['op'] != 'project' ||
              checked.root['input'] is! Map<String, Object?> ||
              (checked.root['input']! as Map<String, Object?>)['op'] != 'scan')) {
        return _denied('execute.preview_scope_invalid');
      }
      final selectedTable = binding.tableIds.single;
      if (binding.authority.schema.tables.length != 1 ||
          binding.authority.schema.tables.single.id != selectedTable ||
          binding.authority.schema.databaseId != binding.databaseId) {
        return _denied('execute.schema_scope_mismatch');
      }
      final scannedTables = _scanTableIds(checked.root);
      if (scannedTables.length != 1 || scannedTables.single != selectedTable ||
          !schema.tables.containsKey(selectedTable)) {
        return _denied('execute.scope_mismatch');
      }
      final operation = preview ? 'preview.read' : 'query.read';
      final grant = _queryGrant(binding, selectedTable, context, operation);
      if (grant == null) return _denied('execute.grant_unavailable');

      final budget = context.budget;
      final maxRows = min(binding.plan.limit, budget?.maxRows ?? 1000);
      final maxBytes = min(maxProviderExecuteFrameBytes, budget?.maxBytes ?? maxProviderExecuteFrameBytes);
      final deadline = context.deadlineUtc;
      final now = DateTime.now().toUtc();
      final remaining = deadline.difference(now);
      final timeout = budget?.timeout.inMilliseconds ?? 30000;
      if (maxRows < page.limit || maxRows < 1 || maxBytes < 1 || timeout < 1 ||
          timeout > 30000 || remaining <= Duration.zero ||
          remaining.inMilliseconds > timeout) {
        return _denied('execute.budget_exceeded');
      }
      final requestId = context.requestId;
      final payload = <String, Object?>{
        'planVersion': 2,
        'planId': binding.planIdentity,
        'modelRevision': binding.plan.revision,
        'schema': <String, Object?>{
          'databaseId': binding.databaseId,
          'revision': checked.schemaRevision,
          'fingerprint': checked.schemaFingerprint,
        },
        'ast': <String, Object?>{
          'schemaVersion': 2,
          'fields': checked.root,
        },
        'parameters': _parameters(checked.parameters),
        'projection': checked.projection,
        'order': <Map<String, Object?>>[
          for (final sort in checked.order)
            <String, Object?>{'columnId': sort.columnId, 'ascending': sort.ascending},
        ],
        'limit': checked.limit,
        'budget': <String, Object?>{
          'maxRows': maxRows,
          'maxBytes': maxBytes,
          'timeoutMs': timeout,
        },
        'deadlineUtc': deadline.toIso8601String(),
        'grantScopes': <Map<String, Object?>>[
          <String, Object?>{
            'resource': <String, Object?>{'kind': 'table', 'id': selectedTable},
            'operations': <String>[operation],
            'policyRevision': grant.policyRevision,
            'grantRevision': grant.grantRevision,
          },
        ],
        'page': <String, Object?>{
          'limit': page.limit,
          'cursor': page.cursor,
        },
      };
      final envelope = <String, Object?>{
        'protocolVersion': 1,
        'requestId': requestId,
        'operation': 'execute',
        'generation': _generation(binding.generation),
        'payload': payload,
      };
      if (_measureJsonBytes(envelope) > maxProviderExecuteFrameBytes) {
        return _denied('execute.frame_too_large');
      }
      final encoded = utf8.encode(jsonEncode(envelope));
      if (encoded.length > maxProviderExecuteFrameBytes) {
        return _denied('execute.frame_too_large');
      }
      context.checkActive();
      return EngineResult.success(ContractPayload(
        schemaVersion: 1,
        fields: _deepFreeze(envelope) as Map<String, Object?>,
      ));
    } on Object {
      return _denied('execute.binding_unavailable');
    }
  }

  QuerySchemaSnapshot _querySchema(RegisteredQueryPlanBinding binding) {
    final snapshot = binding.authority.schema;
    if (snapshot.tables.length != 1 ||
        snapshot.tables.map((table) => table.id).toSet().length !=
            snapshot.tables.length ||
        snapshot.tables.any((table) =>
            table.columns.isEmpty || table.columns.length > 256 ||
            table.columns.map((column) => column.id).toSet().length !=
                table.columns.length)) {
      throw const FormatException('Provider schema scope is invalid.');
    }
    final tables = <String, String>{};
    final columnTypes = <String, String>{};
    final columnTables = <String, String>{};
    final physicalColumns = <String, String>{};
    for (final table in snapshot.tables) {
      tables[table.id] = table.physicalName;
      for (final column in table.columns) {
        columnTypes[column.id] = column.logicalType;
        columnTables[column.id] = table.id;
        physicalColumns[column.id] = column.physicalName;
      }
    }
    return QuerySchemaSnapshot(
      sourceId: snapshot.sourceId,
      revision: snapshot.revision,
      modelRevision: binding.plan.revision,
      fingerprint: snapshot.fingerprint,
      tables: tables,
      columnTypes: columnTypes,
      columnTables: columnTables,
      physicalTables: tables,
      physicalColumns: physicalColumns,
    );
  }

  PermissionGrantSnapshot? _queryGrant(
    RegisteredQueryPlanBinding binding,
    String tableId,
    OperationContext context,
    String operation,
  ) {
    final matches = binding.authority.grants.where((grant) =>
      grant.session.value == binding.session.value &&
      grant.generation == binding.generation &&
      grant.principalId == context.principalId && grant.roleId == context.roleId &&
      grant.scope.resource.kind == 'table' && grant.scope.resource.id == tableId &&
      grant.scope.operations.length == 1 && grant.scope.operations.single == operation &&
      grant.expiresAt.isAfter(DateTime.now().toUtc()),
    ).toList();
    return matches.length == 1 ? matches.single : null;
  }

  List<String> _scanTableIds(Map<String, Object?> node) {
    final op = node['op'];
    if (op == 'scan') {
      final id = node['tableId'];
      return id is String ? <String>[id] : const <String>[];
    }
    final found = <String>[];
    for (final key in const <String>['input', 'left', 'right']) {
      final child = node[key];
      if (child is Map<String, Object?>) found.addAll(_scanTableIds(child));
    }
    return found;
  }

  List<Map<String, Object?>> _parameters(Map<String, TypedValue> values) =>
      <Map<String, Object?>>[
        for (final entry in values.entries)
          <String, Object?>{'name': entry.key, 'value': _typedValue(entry.value)},
      ];

  Map<String, Object?> _typedValue(TypedValue value) => switch (value) {
    NullValue() => <String, Object?>{'kind': 'null'},
    BooleanValue(:final value) => <String, Object?>{'kind': 'boolean', 'value': value},
    IntegerValue(:final value) => <String, Object?>{'kind': 'integer', 'value': value.toString()},
    DecimalValue(:final value) => <String, Object?>{'kind': 'decimal', 'value': value},
    TextValue(:final value) => <String, Object?>{'kind': 'text', 'value': value},
    DateTimeValue(:final value) => <String, Object?>{
      'kind': 'datetime', 'value': value.toUtc().toIso8601String(),
    },
    DateOnlyValue(:final value) => <String, Object?>{'kind': 'date', 'value': value},
    TimeOnlyValue(:final value) => <String, Object?>{'kind': 'time', 'value': value},
    BinaryValue() => throw const FormatException('Binary query parameters are unsupported.'),
  };

  Map<String, Object?> _generation(SourceGenerationStamp generation) =>
      <String, Object?>{
        'projectId': generation.projectId,
        'profileId': generation.profileId,
        'incarnationId': generation.incarnationId,
        'profileRevision': generation.profileRevision,
        'sourceId': generation.sourceId,
      };

  String? _authorizationRef(AuthorizedPlan plan) {
    if (plan.schemaVersion != 2 || plan.fields.length != 1) return null;
    final ref = plan.fields['authorizationRef'];
    return ref is String && RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(ref)
        ? ref
        : null;
  }

  bool _validPlanIdentity(String value) =>
      RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value);

  bool _validPage(PageRequest page) => page.limit >= 1 && page.limit <= 1000 &&
      (page.cursor == null ||
          (page.cursor!.isNotEmpty && page.cursor!.length <= 2048 &&
              !page.cursor!.contains(RegExp(r'[\x00-\x1f\x7f]'))));

  bool _validRequestId(String value) =>
      RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value);

  int min(int a, int b) => a < b ? a : b;

  int _measureJsonBytes(Object? value) {
    if (value == null || value is bool) return 5;
    if (value is num) return 24;
    if (value is String) return value.length * 3 + 2;
    if (value is List<Object?>) {
      var bytes = 2;
      for (final item in value) {
        bytes += _measureJsonBytes(item) + 1;
        if (bytes > maxProviderExecuteFrameBytes) return bytes;
      }
      return bytes;
    }
    if (value is Map<String, Object?>) {
      var bytes = 2;
      for (final entry in value.entries) {
        bytes += entry.key.length * 3 + 4 + _measureJsonBytes(entry.value) + 1;
        if (bytes > maxProviderExecuteFrameBytes) return bytes;
      }
      return bytes;
    }
    throw const FormatException('Unsupported frame value.');
  }

  Object? _deepFreeze(Object? value) {
    if (value is Map<String, Object?>) {
      return Map<String, Object?>.unmodifiable({
        for (final entry in value.entries) entry.key: _deepFreeze(entry.value),
      });
    }
    if (value is List<Object?>) {
      return List<Object?>.unmodifiable(value.map(_deepFreeze));
    }
    return value;
  }

  EngineResult<ContractPayload> _denied(String code) =>
      EngineResult<ContractPayload>.failure(EngineFailure(
        code: code,
        message: 'Provider execution binding is unavailable.',
      ));
}
