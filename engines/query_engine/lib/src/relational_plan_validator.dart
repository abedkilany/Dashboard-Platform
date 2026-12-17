import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Schema names are deliberately excluded: query grammar resolves opaque IDs.
final class QuerySchemaSnapshot {
  QuerySchemaSnapshot({required this.sourceId, required this.revision,
    required Map<String, String> tables, required Map<String, String> columns})
      : tables = Map.unmodifiable(tables), columns = Map.unmodifiable(columns) {
    if (sourceId.isEmpty || revision < 0 || tables.isEmpty || columns.isEmpty) {
      throw ArgumentError('Invalid query schema snapshot.');
    }
  }
  final String sourceId;
  final int revision;
  final Map<String, String> tables;
  /// Column ID to declared logical type.
  final Map<String, String> columns;
}

/// Private checked representation. It cannot be sent directly to a provider.
final class ValidatedRelationalPlan {
  ValidatedRelationalPlan._(this.sourceId, this.schemaRevision, this.root,
      this.parameters, this.projection, this.limit);
  final String sourceId;
  final int schemaRevision;
  final Map<String, Object?> root;
  final Map<String, TypedValue> parameters;
  final List<String> projection;
  final int limit;
}

/// Strict bounded decoder for the D03 private relational grammar.
final class RelationalPlanValidator {
  const RelationalPlanValidator({this.maxDepth = 32, this.maxNodes = 2000,
    this.maxListItems = 1000, this.maxLimit = 1000});
  final int maxDepth, maxNodes, maxListItems, maxLimit;

  ValidatedRelationalPlan validate(QueryPlan plan, QuerySchemaSnapshot schema) {
    if (maxDepth < 1 || maxNodes < 1 || maxListItems < 1 || maxLimit < 1) {
      throw ArgumentError('Validator limits must be positive.');
    }
    if (plan.ast.schemaVersion != 1 || plan.sourceScopes.length != 1 || plan.sourceScopes.single != schema.sourceId ||
        plan.revision != schema.revision || plan.limit < 1 || plan.limit > maxLimit ||
        plan.securityScope.principalId.isEmpty) {
      throw const FormatException('Query plan scope or bounds are invalid.');
    }
    if (plan.parameterValues.length > maxListItems) _fail();
    final params = <String, TypedValue>{};
    for (final parameter in plan.parameterValues) {
      if (parameter.name.isEmpty || parameter.name.length > 128 || params.containsKey(parameter.name) ||
          parameter.value is BinaryValue) {
        throw const FormatException('Invalid query parameter.');
      }
      _validateScalar(parameter.value);
      params[parameter.name] = parameter.value;
    }
    var nodes = 0;
    final referencedColumns = <String>{};
    final root = _node(plan.ast.fields, schema, params, referencedColumns,
      depth: 1, count: () { nodes++; if (nodes > maxNodes) _fail(); });
    if (plan.projection.isEmpty || plan.projection.length > maxListItems ||
        plan.projection.toSet().length != plan.projection.length ||
        plan.projection.any((id) => !schema.columns.containsKey(id))) _fail();
    for (final id in plan.projection) referencedColumns.add(id);
    if (plan.order.length > maxListItems || plan.filters.length > maxListItems ||
        plan.aggregates.length > maxListItems) _fail();
    for (final sort in plan.order) {
      if (!schema.columns.containsKey(sort.columnId)) _fail();
    }
    for (final filter in plan.filters) {
      _predicate(filter.fields, schema, params, referencedColumns,
        depth: 1, count: () { nodes++; if (nodes > maxNodes) _fail(); });
    }
    for (final aggregate in plan.aggregates) {
      _aggregate(aggregate.fields, schema, referencedColumns);
    }
    return ValidatedRelationalPlan._(schema.sourceId, schema.revision,
      Map.unmodifiable(root), Map.unmodifiable(params),
      List.unmodifiable(plan.projection), plan.limit);
  }

  Map<String, Object?> _node(Map<String, Object?> value, QuerySchemaSnapshot schema,
      Map<String, TypedValue> params, Set<String> refs,
      {required int depth, required void Function() count}) {
    count(); if (depth > maxDepth) _fail();
    final op = value['op'];
    if (op is! String) _fail();
    switch (op) {
      case 'scan':
        _keys(value, {'op', 'tableId'});
        final table = _string(value['tableId']);
        if (!schema.tables.containsKey(table)) _fail();
        return {'op': op, 'tableId': table};
      case 'project':
        _keys(value, {'op', 'input', 'columns'});
        final input = _child(value['input'], schema, params, refs, depth, count);
        final columns = _strings(value['columns']);
        if (columns.isEmpty || columns.toSet().length != columns.length) _fail();
        for (final col in columns) { _column(col, schema); refs.add(col); }
        return {'op': op, 'input': input, 'columns': List.unmodifiable(columns)};
      case 'filter':
        _keys(value, {'op', 'input', 'predicate'});
        final input = _child(value['input'], schema, params, refs, depth, count);
        if (value['predicate'] is! Map<String, Object?>) _fail();
        final predicate = _predicate(value['predicate'] as Map<String, Object?>,
          schema, params, refs, depth: depth + 1, count: count);
        return {'op': op, 'input': input, 'predicate': predicate};
      case 'aggregate':
        _keys(value, {'op', 'input', 'groups', 'measures'});
        final input = _child(value['input'], schema, params, refs, depth, count);
        final groups = _strings(value['groups']);
        final measures = _list(value['measures']);
        if (groups.length > maxListItems || measures.isEmpty || measures.length > maxListItems) _fail();
        for (final id in groups) { _column(id, schema); refs.add(id); }
        final checked = measures.map((m) => _aggregate(_map(m), schema, refs)).toList();
        return {'op': op, 'input': input, 'groups': List.unmodifiable(groups),
          'measures': List.unmodifiable(checked)};
      case 'sort':
        _keys(value, {'op', 'input', 'keys'});
        final input = _child(value['input'], schema, params, refs, depth, count);
        final keys = _list(value['keys']);
        if (keys.isEmpty || keys.length > maxListItems) _fail();
        final checked = <Map<String, Object?>>[];
        for (final raw in keys) {
          final key = _map(raw); _keys(key, {'columnId', 'ascending', 'nullsFirst'});
          final id = _string(key['columnId']); _column(id, schema); refs.add(id);
          if (key['ascending'] is! bool || key['nullsFirst'] is! bool) _fail();
          checked.add({'columnId': id, 'ascending': key['ascending'], 'nullsFirst': key['nullsFirst']});
        }
        return {'op': op, 'input': input, 'keys': List.unmodifiable(checked)};
      case 'limit':
        _keys(value, {'op', 'input', 'count'});
        final input = _child(value['input'], schema, params, refs, depth, count);
        final limit = value['count'];
        if (limit is! int || limit < 1 || limit > maxLimit) _fail();
        return {'op': op, 'input': input, 'count': limit};
      default: _fail();
    }
  }

  Map<String, Object?> _child(Object? child, QuerySchemaSnapshot schema,
      Map<String, TypedValue> params, Set<String> refs, int depth,
      void Function() count) {
    if (child is! Map<String, Object?>) _fail();
    return _node(child, schema, params, refs, depth: depth + 1, count: count);
  }

  Map<String, Object?> _predicate(Map<String, Object?> p, QuerySchemaSnapshot schema,
      Map<String, TypedValue> params, Set<String> refs,
      {required int depth, required void Function() count}) {
    count(); if (depth > maxDepth) _fail();
    final op = p['op']; if (op is! String) _fail();
    if (op == 'and' || op == 'or') {
      _keys(p, {'op', 'args'}); final args = _list(p['args']);
      if (args.isEmpty || args.length > maxListItems) _fail();
      return {'op': op, 'args': List.unmodifiable(args.map((a) {
        if (a is! Map<String, Object?>) _fail();
        return _predicate(a, schema, params, refs, depth: depth + 1, count: count);
      }))};
    }
    if (op == 'not') {
      _keys(p, {'op', 'arg'}); final arg = p['arg'];
      if (arg is! Map<String, Object?>) _fail();
      return {'op': op, 'arg': _predicate(arg, schema, params, refs,
        depth: depth + 1, count: count)};
    }
    final unary = op == 'isNull' || op == 'isNotNull';
    const comparisons = {'eq', 'ne', 'lt', 'lte', 'gt', 'gte', 'in'};
    if (!unary && !comparisons.contains(op)) _fail();
    _keys(p, unary ? {'op', 'columnId'} : {'op', 'columnId', 'parameter'});
    final id = _string(p['columnId']); final type = _column(id, schema); refs.add(id);
    if (unary) return {'op': op, 'columnId': id};
    final name = _string(p['parameter']); final value = params[name];
    if (value == null || value is NullValue || !_compatible(type, value)) _fail();
    if ((op == 'lt' || op == 'lte' || op == 'gt' || op == 'gte') &&
        !_ordered(type)) _fail();
    return {'op': op, 'columnId': id, 'parameter': name};
  }

  Map<String, Object?> _aggregate(Map<String, Object?> a, QuerySchemaSnapshot schema,
      Set<String> refs) {
    final fn = a['fn']; if (fn is! String) _fail();
    final allowed = {'countRows', 'count', 'countDistinct', 'sum', 'average', 'min', 'max'};
    if (!allowed.contains(fn)) _fail();
    _keys(a, fn == 'countRows' ? {'fn', 'alias'} : {'fn', 'columnId', 'alias'});
    final alias = _string(a['alias']);
    if (alias.isEmpty) _fail();
    if (fn == 'countRows') return {'fn': fn, 'alias': alias};
    final id = _string(a['columnId']); final type = _column(id, schema); refs.add(id);
    if ((fn == 'sum' || fn == 'average') && !_numeric(type)) _fail();
    if ((fn == 'min' || fn == 'max') && !_ordered(type)) _fail();
    return {'fn': fn, 'columnId': id, 'alias': alias};
  }

  String _column(String id, QuerySchemaSnapshot schema) {
    final type = schema.columns[id]; if (type == null) _fail(); return type;
  }
  void _validateScalar(TypedValue v) {
    if (v is DecimalValue && (v.value.length > 256 ||
        !RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$').hasMatch(v.value))) _fail();
    if (v is TextValue && v.value.length > 4096) _fail();
  }
  bool _compatible(String t, TypedValue v) => switch (t) {
    'boolean' => v is BooleanValue,
    'integer' => v is IntegerValue,
    'decimal' => v is IntegerValue || v is DecimalValue,
    'text' => v is TextValue,
    'datetime' => v is DateTimeValue,
    _ => false,
  };
  bool _numeric(String t) => t == 'integer' || t == 'decimal';
  bool _ordered(String t) => _numeric(t) || t == 'text' || t == 'datetime';
  void _keys(Map<String, Object?> m, Set<String> expected) {
    if (m.keys.toSet().length != expected.length || !m.keys.toSet().containsAll(expected)) _fail();
  }
  List<Object?> _list(Object? v) {
    if (v is! List<Object?> || v.length > maxListItems) _fail(); return v;
  }
  List<String> _strings(Object? v) => _list(v).map(_string).toList();
  Map<String, Object?> _map(Object? v) { if (v is! Map<String, Object?>) _fail(); return v; }
  String _string(Object? v) { if (v is! String || v.isEmpty) _fail(); return v; }
  Never _fail() => throw const FormatException('Unsupported or invalid relational query.');
}
