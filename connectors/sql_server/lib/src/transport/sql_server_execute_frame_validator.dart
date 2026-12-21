import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Fail-closed validation for the exact W02 R1 in-process execute frame.
abstract final class SqlServerExecuteFrameValidator {
  static const _outerKeys = {
    'protocolVersion',
    'requestId',
    'operation',
    'generation',
    'payload',
  };
  static const _payloadKeys = {
    'planVersion',
    'planId',
    'modelRevision',
    'schema',
    'ast',
    'parameters',
    'projection',
    'order',
    'limit',
    'budget',
    'deadlineUtc',
    'grantScopes',
    'page',
  };
  static final _opaqueId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static final _schemaId = RegExp(
    r'^sqlserver:v1:database:[A-Za-z0-9_-]+:[A-Za-z0-9_-]+$',
  );
  static final _objectId = RegExp(
    r'^sqlserver:v1:object:[A-Za-z0-9_-]+:[A-Za-z0-9_-]+:[A-Za-z0-9_-]+:[A-Za-z0-9_-]+$',
  );
  static final _columnId = RegExp(
    r'^sqlserver:v1:column:[A-Za-z0-9_-]+:[A-Za-z0-9_-]+$',
  );
  static final _fingerprint = RegExp(r'^sha256:[0-9a-f]{64}$');

  static Map<String, Object?>? validate({
    required ContractPayload frame,
    required SourceGenerationStamp generation,
    required OperationContext context,
    required PageRequest page,
  }) {
    if (frame.schemaVersion != 1 || !_keys(frame.fields, _outerKeys))
      return null;
    final id = frame.fields['requestId'];
    final raw = frame.fields['payload'];
    if (frame.fields['protocolVersion'] != 1 ||
        frame.fields['operation'] != 'execute' ||
        id is! String ||
        !_opaqueId.hasMatch(id) ||
        id != context.requestId ||
        !_generation(frame.fields['generation'], generation) ||
        raw is! Map<String, Object?> ||
        raw.containsKey('sessionId') ||
        !_keys(raw, _payloadKeys) ||
        !_payload(raw, generation, context, page)) {
      return null;
    }
    final size = <int>[0];
    final frozen = _freeze(frame.fields, 0, size);
    return size.single <= 1024 * 1024 && frozen is Map<String, Object?>
        ? frozen
        : null;
  }

  static bool _payload(
    Map<String, Object?> payload,
    SourceGenerationStamp generation,
    OperationContext context,
    PageRequest page,
  ) {
    if (payload['planVersion'] != 2 ||
        payload['planId'] is! String ||
        !_opaqueId.hasMatch(payload['planId'] as String) ||
        payload['modelRevision'] != context.modelRevision ||
        payload['limit'] is! int ||
        (payload['limit'] as int) < 1 ||
        (payload['limit'] as int) > 1000 ||
        context.projectId != generation.projectId ||
        context.principalId == null ||
        context.principalId!.trim().isEmpty ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != generation.sourceId) {
      return false;
    }

    final schema = payload['schema'];
    if (schema is! Map<String, Object?> ||
        !_keys(schema, const {'databaseId', 'revision', 'fingerprint'}) ||
        schema['databaseId'] is! String ||
        !_schemaId.hasMatch(schema['databaseId'] as String) ||
        schema['revision'] is! int ||
        (schema['revision'] as int) < 1 ||
        schema['fingerprint'] is! String ||
        !_fingerprint.hasMatch(schema['fingerprint'] as String)) {
      return false;
    }

    final projection = payload['projection'];
    final order = payload['order'];
    final parameters = payload['parameters'];
    final scopesForIntent = payload['grantScopes'];
    if (scopesForIntent is! List<Object?> ||
        scopesForIntent.length != 1 ||
        scopesForIntent.single is! Map<String, Object?> ||
        (scopesForIntent.single as Map<String, Object?>)['operations']
            is! List<Object?>)
      return false;
    final operationsForIntent =
        (scopesForIntent.single as Map<String, Object?>)['operations']!
            as List<Object?>;
    final preview =
        operationsForIntent.length == 1 &&
        operationsForIntent.single == 'preview.read';
    final astValue = payload['ast'];
    final aggregateNode = _aggregateNode(astValue);
    final aggregate = aggregateNode != null;
    final validOutputs = aggregate ? _aggregateOutputs(aggregateNode) : null;
    if (projection is! List<Object?> ||
        projection.isEmpty ||
        projection.length > 256 ||
        projection.any(
          (id) =>
              id is! String ||
              (aggregate
                  ? !(validOutputs?.contains(id) ?? false)
                  : !_columnId.hasMatch(id)),
        ) ||
        projection.toSet().length != projection.length ||
        order is! List<Object?> ||
        parameters is! List<Object?> ||
        (preview && (order.isNotEmpty || parameters.isNotEmpty))) {
      return false;
    }

    final tableId = _scanProjectTable(payload['ast'], preview: preview);
    if (tableId == null || !_objectId.hasMatch(tableId)) return false;
    final astProjection = aggregate ? null : _projectedColumns(payload['ast']);
    if (astProjection != null && !_sameList(astProjection, projection))
      return false;
    if (parameters.length > 100 ||
        order.length > 128 ||
        parameters.any((item) => !_parameter(item)) ||
        order.any(
          (item) =>
              item is! Map<String, Object?> ||
              !_keys(item, const {'columnId', 'ascending'}) ||
              item['columnId'] is! String ||
              (aggregate
                  ? !(validOutputs?.contains(item['columnId']) ?? false)
                  : !_columnId.hasMatch(item['columnId'] as String)) ||
              item['ascending'] is! bool,
        ))
      return false;
    final encodedSource = _sourceIdPart(tableId);
    if (encodedSource == null ||
        _decodePart(encodedSource) != generation.sourceId)
      return false;

    final budget = payload['budget'];
    if (budget is! Map<String, Object?> ||
        !_keys(budget, const {'maxRows', 'maxBytes', 'timeoutMs'}) ||
        budget['maxRows'] is! int ||
        (budget['maxRows'] as int) < 1 ||
        (budget['maxRows'] as int) > 1000 ||
        (payload['limit'] as int) > (budget['maxRows'] as int) ||
        budget['maxBytes'] is! int ||
        (budget['maxBytes'] as int) < 1 ||
        (budget['maxBytes'] as int) > 1024 * 1024 ||
        budget['timeoutMs'] is! int ||
        (budget['timeoutMs'] as int) < 1 ||
        (budget['timeoutMs'] as int) > 30000) {
      return false;
    }
    final requestBudget = context.budget;
    if (requestBudget != null &&
        ((budget['maxRows'] as int) > requestBudget.maxRows ||
            (budget['maxBytes'] as int) > requestBudget.maxBytes ||
            Duration(milliseconds: budget['timeoutMs'] as int) >
                requestBudget.timeout)) {
      return false;
    }

    final deadlineText = payload['deadlineUtc'];
    if (deadlineText is! String) return false;
    final deadline = DateTime.tryParse(deadlineText);
    if (deadline == null ||
        !deadline.isUtc ||
        deadline.isAfter(context.deadlineUtc) ||
        !deadline.isAfter(DateTime.now().toUtc()) ||
        deadline.difference(DateTime.now().toUtc()).inMilliseconds >
            (budget['timeoutMs'] as int)) {
      return false;
    }

    final scopes = payload['grantScopes'];
    if (scopes is! List<Object?> || scopes.length != 1) return false;
    final scope = scopes.single;
    if (scope is! Map<String, Object?> ||
        !_keys(scope, const {
          'resource',
          'operations',
          'policyRevision',
          'grantRevision',
        }) ||
        scope['resource'] is! Map<String, Object?> ||
        !_keys(scope['resource']! as Map<String, Object?>, const {
          'kind',
          'id',
        }) ||
        (scope['resource']! as Map<String, Object?>)['kind'] != 'table' ||
        (scope['resource']! as Map<String, Object?>)['id'] != tableId ||
        scope['operations'] is! List<Object?> ||
        (!(scope['operations'] as List<Object?>).lengthEquals(['query.read']) &&
            !(scope['operations'] as List<Object?>).lengthEquals([
              'preview.read',
            ]) &&
            !(scope['operations'] as List<Object?>).lengthEquals([
              'import.read',
            ])) ||
        scope['policyRevision'] is! int ||
        (scope['policyRevision'] as int) < 1 ||
        scope['grantRevision'] is! int ||
        (scope['grantRevision'] as int) < 1) {
      return false;
    }

    final wirePage = payload['page'];
    return wirePage is Map<String, Object?> &&
        _keys(wirePage, const {'limit', 'cursor'}) &&
        wirePage['limit'] == page.limit &&
        page.limit >= 1 &&
        page.limit <= (payload['limit'] as int) &&
        (!preview || page.limit == payload['limit']) &&
        wirePage['cursor'] == page.cursor &&
        (page.cursor == null ||
            (page.cursor!.isNotEmpty &&
                page.cursor!.length <= 2048 &&
                !page.cursor!.contains(RegExp(r'[\x00-\x1f\x7f]'))));
  }

  static String? _scanProjectTable(Object? ast, {required bool preview}) {
    if (ast is! Map<String, Object?>) return null;
    Object? node = ast;
    var depth = 0;
    while (node is Map<String, Object?> && ++depth <= 8) {
      final op = node['op'];
      if (op == 'scan') {
        if (!_keys(node, const {'op', 'tableId'}) || node['tableId'] is! String)
          return null;
        return node['tableId'] as String;
      }
      if (!preview && op == 'aggregate') {
        final rootOp = ast['op'];
        if ((depth != 1 &&
                !(depth == 2 && (rootOp == 'sort' || rootOp == 'limit'))) ||
            !_keys(node, const {'op', 'input', 'groups', 'measures'}) ||
            node['groups'] is! List<Object?> ||
            node['measures'] is! List<Object?>)
          return null;
        node = node['input'];
        continue;
      }
      if (op == 'project') {
        if (!_keys(node, const {'op', 'input', 'columns'}) ||
            node['columns'] is! List<Object?> ||
            (node['columns'] as List<Object?>).isEmpty ||
            (node['columns'] as List<Object?>).length > 256 ||
            (node['columns'] as List<Object?>).any(
              (id) => id is! String || !_columnId.hasMatch(id),
            ))
          return null;
      } else if (!preview && op == 'filter') {
        if (!_keys(node, const {'op', 'input', 'predicate'}) ||
            node['predicate'] is! Map<String, Object?>)
          return null;
      } else if (!preview && op == 'limit') {
        if (!_keys(node, const {'op', 'input', 'count'}) ||
            node['count'] is! int ||
            (node['count'] as int) < 1 ||
            (node['count'] as int) > 1000)
          return null;
      } else if (!preview && op == 'sort') {
        if (depth != 1 ||
            !_keys(node, const {'op', 'input', 'keys'}) ||
            node['keys'] is! List<Object?>)
          return null;
      } else {
        return null;
      }
      node = node['input'];
    }
    return null;
  }

  static Set<String>? _aggregateOutputs(Map<String, Object?> ast) {
    if (!_keys(ast, const {'op', 'input', 'groups', 'measures'}) ||
        ast['groups'] is! List<Object?> ||
        ast['measures'] is! List<Object?>)
      return null;
    final outputs = <String>{};
    for (final group in ast['groups']! as List<Object?>) {
      if (group is! String || !_columnId.hasMatch(group) || !outputs.add(group))
        return null;
    }
    final measures = ast['measures']! as List<Object?>;
    if (measures.isEmpty || measures.length > 128) return null;
    for (final measure in measures) {
      if (measure is! Map<String, Object?> ||
          measure['fn'] is! String ||
          !(measure['fn'] == 'countRows' ||
              measure['fn'] == 'count' ||
              measure['fn'] == 'countDistinct' ||
              measure['fn'] == 'sum' ||
              measure['fn'] == 'average' ||
              measure['fn'] == 'min' ||
              measure['fn'] == 'max') ||
          !(measure['fn'] == 'countRows'
              ? _keys(measure, const {'fn', 'alias'})
              : _keys(measure, const {'fn', 'columnId', 'alias'}) &&
                    measure['columnId'] is String &&
                    _columnId.hasMatch(measure['columnId'] as String)) ||
          measure['alias'] is! String ||
          (measure['alias']! as String).isEmpty ||
          (measure['alias']! as String).length > 128 ||
          (measure['alias']! as String).contains(RegExp(r'[\x00-\x1f\x7f]')) ||
          !outputs.add(measure['alias']! as String))
        return null;
    }
    return outputs;
  }

  static Map<String, Object?>? _aggregateNode(Object? ast) {
    if (ast is! Map<String, Object?>) return null;
    var node = ast;
    var depth = 0;
    while (++depth <= 3) {
      if (node['op'] == 'aggregate') return node;
      if (depth > 1 ||
          (node['op'] != 'sort' && node['op'] != 'limit') ||
          node['input'] is! Map<String, Object?>)
        return null;
      node = node['input']! as Map<String, Object?>;
    }
    return null;
  }

  static bool _parameter(Object? value) {
    if (value is! Map<String, Object?> ||
        !_keys(value, const {'name', 'value'}) ||
        value['name'] is! String ||
        (value['name'] as String).isEmpty ||
        (value['name'] as String).length > 128 ||
        value['value'] is! Map<String, Object?>)
      return false;
    final scalar = value['value']! as Map<String, Object?>;
    final kind = scalar['kind'];
    if (kind == 'null') return _keys(scalar, const {'kind'});
    if (!_keys(scalar, const {'kind', 'value'})) return false;
    final raw = scalar['value'];
    return switch (kind) {
      'boolean' => raw is bool,
      'integer' =>
        raw is String && RegExp(r'^(0|-?[1-9][0-9]*)$').hasMatch(raw),
      'decimal' =>
        raw is String &&
            raw.length <= 512 &&
            RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$').hasMatch(raw),
      'text' => raw is String && raw.length <= 4096,
      'date' => raw is String && _isSqlDate(raw),
      'time' =>
        raw is String &&
            RegExp(
              r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]{1,7})?$',
            ).hasMatch(raw),
      'datetime' =>
        raw is String &&
            raw.endsWith('Z') &&
            DateTime.tryParse(raw)?.isUtc == true,
      _ => false,
    };
  }

  static bool _isSqlDate(String value) {
    if (value.length != 10 || value.startsWith('0000-')) return false;
    try {
      DateOnlyValue(value);
      return true;
    } on ArgumentError {
      return false;
    }
  }

  static List<String>? _projectedColumns(Object? ast) {
    if (ast is! Map<String, Object?>) return null;
    Object? node = ast;
    List<String>? found;
    var depth = 0;
    while (node is Map<String, Object?> && ++depth <= 8) {
      if (node['op'] == 'scan') return found;
      if (node['op'] == 'aggregate') return null;
      if (node['op'] != 'project' ||
          node['columns'] is! List<Object?> ||
          found != null)
        return null;
      found = (node['columns']! as List<Object?>).cast<String>();
      node = node['input'];
    }
    return null;
  }

  static bool _generation(Object? value, SourceGenerationStamp expected) =>
      value is Map<String, Object?> &&
      _keys(value, const {
        'projectId',
        'profileId',
        'incarnationId',
        'profileRevision',
        'sourceId',
      }) &&
      value['projectId'] == expected.projectId &&
      value['profileId'] == expected.profileId &&
      value['incarnationId'] == expected.incarnationId &&
      value['profileRevision'] == expected.profileRevision &&
      value['sourceId'] == expected.sourceId;

  static bool _keys(Map<String, Object?> value, Set<String> expected) =>
      value.length == expected.length &&
      value.keys.toSet().containsAll(expected);

  static bool _sameList(List<Object?> left, List<Object?> right) =>
      left.length == right.length &&
      List.generate(
        left.length,
        (i) => left[i] == right[i],
      ).every((same) => same);

  static String? _sourceIdPart(String tableId) {
    final parts = tableId.split(':');
    return parts.length == 7 ? parts[3] : null;
  }

  static String? _decodePart(String encoded) {
    try {
      final normalized = encoded.replaceAll('-', '+').replaceAll('_', '/');
      final bytes = base64.decode(
        normalized.padRight((normalized.length + 3) ~/ 4 * 4, '='),
      );
      if (base64Url.encode(bytes).replaceAll('=', '') != encoded) return null;
      final decoded = utf8.decode(bytes, allowMalformed: false);
      return decoded.isNotEmpty ? decoded : null;
    } on Object {
      return null;
    }
  }

  static Object? _freeze(Object? value, int depth, List<int> size) {
    if (depth > 64) return null;
    if (value == null || value is bool || value is num) {
      size[0] += 8;
      return size[0] <= 1024 * 1024 ? value : null;
    }
    if (value is String) {
      if (value.length > 1024 * 1024) return null;
      size[0] += value.length * 4 + 4;
      return size[0] <= 1024 * 1024 ? value : null;
    }
    if (value is Map) {
      if (value.length > 10000) return null;
      size[0] += 8;
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        if (entry.key is! String) return null;
        final item = _freeze(entry.value, depth + 1, size);
        if (item == null && entry.value != null) return null;
        result[entry.key as String] = item;
      }
      return size[0] <= 1024 * 1024
          ? Map<String, Object?>.unmodifiable(result)
          : null;
    }
    if (value is Iterable) {
      final result = <Object?>[];
      for (final entry in value) {
        size[0] += 4;
        final item = _freeze(entry, depth + 1, size);
        if (item == null && entry != null) return null;
        result.add(item);
      }
      return size[0] <= 1024 * 1024 ? List<Object?>.unmodifiable(result) : null;
    }
    return null;
  }
}

extension on List<Object?> {
  bool lengthEquals(List<Object?> values) =>
      length == values.length &&
      List.generate(
        length,
        (index) => this[index] == values[index],
      ).every((same) => same);
}
