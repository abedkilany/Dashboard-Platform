import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Authorized relationships are supplied by a trusted model snapshot, never by
/// the query payload. Only the named pair can be joined.
final class AuthorizedJoin {
  const AuthorizedJoin({
    required this.leftTable,
    required this.rightTable,
    required this.leftColumn,
    required this.rightColumn,
  });
  final String leftTable, rightTable, leftColumn, rightColumn;
}

final class QuerySchemaSnapshot {
  QuerySchemaSnapshot({
    required this.sourceId,
    required this.revision,
    int? modelRevision,
    this.fingerprint,
    required Map<String, String> tables,
    required Map<String, String> columnTypes,
    required Map<String, String> columnTables,
    Map<String, String> physicalTables = const {},
    Map<String, List<String>> physicalTableComponents = const {},
    Map<String, String> physicalColumns = const {},
    Map<String, AuthorizedJoin> joins = const {},
  }) : modelRevision = modelRevision ?? revision,
       tables = Map.unmodifiable(tables),
       columnTypes = Map.unmodifiable(columnTypes),
       columnTables = Map.unmodifiable(columnTables),
       physicalTables = Map.unmodifiable(physicalTables),
       physicalTableComponents = Map.unmodifiable({
         for (final entry in physicalTableComponents.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       physicalColumns = Map.unmodifiable(physicalColumns),
       joins = Map.unmodifiable(joins) {
    if (sourceId.isEmpty ||
        revision < 0 ||
        this.modelRevision < 0 ||
        tables.isEmpty ||
        columnTypes.isEmpty ||
        columnTypes.keys
            .toSet()
            .difference(columnTables.keys.toSet())
            .isNotEmpty ||
        columnTables.keys
            .toSet()
            .difference(columnTypes.keys.toSet())
            .isNotEmpty) {
      throw ArgumentError('Invalid query schema snapshot.');
    }
    for (final entry in columnTables.entries) {
      if (!tables.containsKey(entry.value))
        throw ArgumentError('Column has unknown owner table.');
    }
    for (final entry in this.physicalTableComponents.entries) {
      if (!tables.containsKey(entry.key) ||
          entry.value.isEmpty ||
          entry.value.any(
            (part) =>
                part.isEmpty || part.contains('\\') || part.contains('\u0000'),
          )) {
        throw ArgumentError('Physical table components are invalid.');
      }
    }
    for (final join in joins.values) {
      if (!tables.containsKey(join.leftTable) ||
          !tables.containsKey(join.rightTable) ||
          columnTables[join.leftColumn] != join.leftTable ||
          columnTables[join.rightColumn] != join.rightTable ||
          columnTypes[join.leftColumn] != columnTypes[join.rightColumn]) {
        throw ArgumentError('Join is not valid for the authorized schema.');
      }
    }
  }
  final String sourceId;
  final int revision;
  final int modelRevision;
  final String? fingerprint;
  final Map<String, String> tables;
  final Map<String, String> columnTypes;
  final Map<String, String> columnTables;

  /// Trusted physical names resolved from the authorized source snapshot.
  final Map<String, String> physicalTables;
  final Map<String, List<String>> physicalTableComponents;
  final Map<String, String> physicalColumns;
  final Map<String, AuthorizedJoin> joins;
}

final class _CheckedNode {
  const _CheckedNode(this.ast, this.tables, this.columns, this.limit);
  final Map<String, Object?> ast;
  final Set<String> tables;
  final Set<String> columns;
  final int? limit;
}

/// Private checked representation, intentionally not a provider execution plan.
final class ValidatedRelationalPlan {
  ValidatedRelationalPlan._(
    this.sourceId,
    this.schemaRevision,
    this.root,
    this.parameters,
    this.projection,
    this.order,
    this.limit,
    this.astSchemaVersion,
    this.schemaFingerprint,
  );
  final String sourceId;
  final int schemaRevision;
  final Map<String, Object?> root;
  final Map<String, TypedValue> parameters;
  final List<String> projection;
  final List<QuerySort> order;
  final int limit;
  final int astSchemaVersion;
  final String? schemaFingerprint;
}

/// Strict bounded decoder for the private relational grammar in the W3 draft.
final class RelationalPlanValidator {
  const RelationalPlanValidator({
    this.maxDepth = 32,
    this.maxNodes = 2000,
    this.maxListItems = 1000,
    this.maxInItems = 100,
    this.maxLimit = 1000,
  });
  final int maxDepth, maxNodes, maxListItems, maxInItems, maxLimit;

  /// S02 authorization must enter through this version-pinned path. The
  /// general [validate] method remains for preserved S01 source compatibility.
  ValidatedRelationalPlan validateV2(
    QueryPlan plan,
    QuerySchemaSnapshot schema,
  ) {
    if (plan.ast.schemaVersion != 2) _fail();
    return validate(plan, schema);
  }

  ValidatedRelationalPlan validate(QueryPlan plan, QuerySchemaSnapshot schema) {
    if (maxDepth < 1 ||
        maxNodes < 1 ||
        maxListItems < 1 ||
        maxInItems < 1 ||
        maxLimit < 1) {
      throw ArgumentError('Validator limits must be positive.');
    }
    final astSchemaVersion = plan.ast.schemaVersion;
    if ((astSchemaVersion != 1 && astSchemaVersion != 2) ||
        plan.sourceScopes.length != 1 ||
        plan.sourceScopes.single != schema.sourceId ||
        plan.revision != schema.modelRevision ||
        plan.limit < 1 ||
        plan.limit > maxLimit ||
        plan.securityScope.principalId.isEmpty ||
        (plan.securityScope.roleId?.isEmpty ?? false) ||
        (astSchemaVersion == 2 &&
            (schema.fingerprint == null || schema.fingerprint!.isEmpty)))
      _fail();
    if ((astSchemaVersion == 2 &&
            (plan.filters.isNotEmpty || plan.aggregates.isNotEmpty)) ||
        plan.parameterValues.length > maxListItems ||
        plan.projection.isEmpty ||
        plan.projection.length > maxListItems ||
        plan.order.length > maxListItems ||
        plan.filters.length > maxListItems ||
        plan.aggregates.length > maxListItems)
      _fail();

    final params = <String, TypedValue>{};
    for (final parameter in plan.parameterValues) {
      if (parameter.name.isEmpty ||
          parameter.name.length > 128 ||
          params.containsKey(parameter.name) ||
          parameter.value is BinaryValue)
        _fail();
      _validateScalar(parameter.value);
      params[parameter.name] = parameter.value;
    }

    var nodes = 0;
    void count() {
      nodes++;
      if (nodes > maxNodes) _fail();
    }

    final root = _node(plan.ast.fields, schema, params, depth: 1, count: count);
    final foldedGroupLimit = _foldedGroupLimit(plan.ast.fields);
    if (foldedGroupLimit != null && plan.limit != foldedGroupLimit + 1) _fail();
    if (plan.projection.toSet().length != plan.projection.length ||
        plan.projection.any((id) => !root.columns.contains(id)))
      _fail();
    final astSorts = <List<Map<String, Object?>>>[];
    void collectSorts(Map<String, Object?> node) {
      if (node['op'] == 'sort') astSorts.add(_mapList(node['keys']));
      for (final key in const ['input', 'left', 'right']) {
        final child = node[key];
        if (child is Map<String, Object?>) collectSorts(child);
      }
    }

    collectSorts(root.ast);
    final finalSortOnly = root.ast['op'] == 'sort';
    // Sort placement changes relational meaning. The SQL compiler emits the
    // mirrored order at the outermost query; allowing a child sort would
    // silently hoist it across filters, projections, joins, aggregates or a
    // limit. Only the final root sort is representable by this contract.
    if (astSorts.length > 1 ||
        (astSorts.isNotEmpty && !finalSortOnly) ||
        (finalSortOnly && astSorts.length != 1) ||
        (astSorts.isEmpty && plan.order.isNotEmpty) ||
        (astSorts.length == 1 && astSorts.single.length != plan.order.length))
      _fail();
    final orderIds = <String>{};
    for (var i = 0; i < plan.order.length; i++) {
      final item = plan.order[i];
      final astKey = astSorts.single[i];
      if (!root.columns.contains(item.columnId) ||
          !orderIds.add(item.columnId) ||
          astKey['columnId'] != item.columnId ||
          astKey['ascending'] != item.ascending)
        _fail();
    }
    final aliases = <String>{};
    for (final aggregate in plan.aggregates) {
      final checked = _aggregate(
        aggregate.fields,
        schema,
        root.tables,
        root.columns,
      );
      if (!aliases.add(checked['alias']! as String)) _fail();
    }
    for (final filter in plan.filters) {
      _predicate(
        filter.fields,
        schema,
        params,
        root.tables,
        availableColumns: root.columns,
        depth: 1,
        count: count,
      );
    }
    return ValidatedRelationalPlan._(
      schema.sourceId,
      schema.revision,
      _deepFreeze(root.ast) as Map<String, Object?>,
      Map.unmodifiable(params),
      List.unmodifiable(plan.projection),
      List.unmodifiable(plan.order),
      plan.limit,
      astSchemaVersion,
      schema.fingerprint,
    );
  }

  _CheckedNode _node(
    Map<String, Object?> value,
    QuerySchemaSnapshot schema,
    Map<String, TypedValue> params, {
    required int depth,
    required void Function() count,
  }) {
    count();
    if (depth > maxDepth) _fail();
    final op = value['op'];
    if (op is! String) _fail();
    switch (op) {
      case 'scan':
        _keys(value, {'op', 'tableId'});
        final table = _string(value['tableId']);
        if (!schema.tables.containsKey(table)) _fail();
        final columns = schema.columnTables.entries
            .where((e) => e.value == table)
            .map((e) => e.key)
            .toSet();
        return _CheckedNode(
          {'op': op, 'tableId': table},
          {table},
          columns,
          null,
        );
      case 'project':
        _keys(value, {'op', 'input', 'columns'});
        final input = _child(value['input'], schema, params, depth, count);
        final columns = _strings(value['columns']);
        if (columns.isEmpty || columns.toSet().length != columns.length)
          _fail();
        if (!input.columns.containsAll(columns)) _fail();
        return _CheckedNode(
          {
            'op': op,
            'input': input.ast,
            'columns': List<String>.unmodifiable(columns),
          },
          input.tables,
          columns.toSet(),
          input.limit,
        );
      case 'filter':
        _keys(value, {'op', 'input', 'predicate'});
        final input = _child(value['input'], schema, params, depth, count);
        final raw = value['predicate'];
        if (raw is! Map<String, Object?>) _fail();
        final predicate = _predicate(
          raw,
          schema,
          params,
          input.tables,
          availableColumns: input.columns,
          depth: depth + 1,
          count: count,
        );
        return _CheckedNode(
          {'op': op, 'input': input.ast, 'predicate': predicate},
          input.tables,
          input.columns,
          input.limit,
        );
      case 'aggregate':
        _keys(
          value,
          value.containsKey('maxGroups')
              ? {'op', 'input', 'groups', 'measures', 'maxGroups'}
              : {'op', 'input', 'groups', 'measures'},
        );
        final input = _child(value['input'], schema, params, depth, count);
        final groups = _strings(value['groups']);
        final measures = _list(value['measures']);
        final hasMaxGroups = value.containsKey('maxGroups');
        final maxGroups = value['maxGroups'];
        if (groups.toSet().length != groups.length ||
            measures.isEmpty ||
            (hasMaxGroups &&
                (groups.isEmpty ||
                    maxGroups is! int ||
                    maxGroups < 1 ||
                    maxGroups >= maxLimit))) {
          _fail();
        }
        for (final id in groups) {
          if (!input.columns.contains(id)) _fail();
          _columnForScope(id, schema, input.tables);
        }
        final aliases = <String>{};
        final checked = measures.map((m) {
          final agg = _aggregate(_map(m), schema, input.tables, input.columns);
          final alias = agg['alias']! as String;
          if (groups.contains(alias) || !aliases.add(alias)) _fail();
          return agg;
        }).toList();
        final output = {...groups, ...aliases};
        return _CheckedNode(
          {
            'op': op,
            'input': input.ast,
            'groups': List<String>.unmodifiable(groups),
            'measures': List<Map<String, Object?>>.unmodifiable(checked),
            if (hasMaxGroups) 'maxGroups': maxGroups,
          },
          input.tables,
          output,
          input.limit,
        );
      case 'sort':
        _keys(value, {'op', 'input', 'keys'});
        final input = _child(value['input'], schema, params, depth, count);
        final keys = _list(value['keys']);
        if (keys.isEmpty) _fail();
        final seen = <String>{};
        final checked = <Map<String, Object?>>[];
        for (final raw in keys) {
          final key = _map(raw);
          _keys(key, {'columnId', 'ascending', 'nullsFirst'});
          final id = _string(key['columnId']);
          if (!input.columns.contains(id) ||
              !seen.add(id) ||
              key['ascending'] is! bool ||
              key['nullsFirst'] is! bool)
            _fail();
          checked.add({
            'columnId': id,
            'ascending': key['ascending'],
            'nullsFirst': key['nullsFirst'],
          });
        }
        return _CheckedNode(
          {
            'op': op,
            'input': input.ast,
            'keys': List<Map<String, Object?>>.unmodifiable(checked),
          },
          input.tables,
          input.columns,
          input.limit,
        );
      case 'limit':
        _keys(value, {'op', 'input', 'count'});
        final input = _child(value['input'], schema, params, depth, count);
        final limit = value['count'];
        if (limit is! int || limit < 1 || limit > maxLimit) _fail();
        return _CheckedNode(
          {'op': op, 'input': input.ast, 'count': limit},
          input.tables,
          input.columns,
          input.limit == null
              ? limit
              : (input.limit! < limit ? input.limit : limit),
        );
      case 'join':
        _keys(value, {'op', 'left', 'right', 'relationId', 'kind'});
        final left = _child(value['left'], schema, params, depth, count);
        final right = _child(value['right'], schema, params, depth, count);
        final relationId = _string(value['relationId']);
        final relation = schema.joins[relationId];
        final kind = value['kind'];
        if (relation == null ||
            (kind != 'inner' && kind != 'left') ||
            left.tables.contains(relation.rightTable) ||
            right.tables.contains(relation.leftTable) ||
            !left.tables.contains(relation.leftTable) ||
            !right.tables.contains(relation.rightTable) ||
            !left.columns.contains(relation.leftColumn) ||
            !right.columns.contains(relation.rightColumn) ||
            left.tables.intersection(right.tables).isNotEmpty ||
            left.columns.intersection(right.columns).isNotEmpty)
          _fail();
        // Join equality is fixed by the trusted model relation; no caller keys.
        // Child limits do not bound join output because fanout can expand rows.
        return _CheckedNode(
          {
            'op': op,
            'left': left.ast,
            'right': right.ast,
            'relationId': relationId,
            'kind': kind,
          },
          {...left.tables, ...right.tables},
          {...left.columns, ...right.columns},
          null,
        );
      default:
        _fail();
    }
  }

  _CheckedNode _child(
    Object? child,
    QuerySchemaSnapshot schema,
    Map<String, TypedValue> params,
    int depth,
    void Function() count,
  ) {
    if (child is! Map<String, Object?>) _fail();
    return _node(child, schema, params, depth: depth + 1, count: count);
  }

  Map<String, Object?> _predicate(
    Map<String, Object?> p,
    QuerySchemaSnapshot schema,
    Map<String, TypedValue> params,
    Set<String> tables, {
    required Set<String> availableColumns,
    required int depth,
    required void Function() count,
  }) {
    count();
    if (depth > maxDepth) _fail();
    final op = p['op'];
    if (op is! String) _fail();
    if (op == 'and' || op == 'or') {
      _keys(p, {'op', 'args'});
      final args = _list(p['args']);
      if (args.isEmpty) _fail();
      return {
        'op': op,
        'args': List<Map<String, Object?>>.unmodifiable(
          args.map((a) {
            if (a is! Map<String, Object?>) _fail();
            return _predicate(
              a,
              schema,
              params,
              tables,
              availableColumns: availableColumns,
              depth: depth + 1,
              count: count,
            );
          }),
        ),
      };
    }
    if (op == 'not') {
      _keys(p, {'op', 'arg'});
      final arg = p['arg'];
      if (arg is! Map<String, Object?>) _fail();
      return {
        'op': op,
        'arg': _predicate(
          arg,
          schema,
          params,
          tables,
          availableColumns: availableColumns,
          depth: depth + 1,
          count: count,
        ),
      };
    }
    final unary = op == 'isNull' || op == 'isNotNull';
    const comparisons = {'eq', 'ne', 'lt', 'lte', 'gt', 'gte', 'in'};
    if (!unary && !comparisons.contains(op)) _fail();
    _keys(
      p,
      unary
          ? {'op', 'columnId'}
          : (op == 'in'
                ? {'op', 'columnId', 'parameters'}
                : {'op', 'columnId', 'parameter'}),
    );
    final id = _string(p['columnId']);
    if (!availableColumns.contains(id)) _fail();
    final type = _columnForScope(id, schema, tables);
    if (unary) return {'op': op, 'columnId': id};
    if (op == 'in') {
      final names = _strings(p['parameters']);
      if (names.isEmpty ||
          names.length > maxInItems ||
          names.toSet().length != names.length)
        _fail();
      for (final name in names) {
        final v = params[name];
        if (v == null || v is NullValue || !_compatible(type, v)) _fail();
      }
      return {
        'op': op,
        'columnId': id,
        'parameters': List<String>.unmodifiable(names),
      };
    }
    final name = _string(p['parameter']);
    final v = params[name];
    if (v == null || v is NullValue || !_compatible(type, v)) _fail();
    if ((op == 'lt' || op == 'lte' || op == 'gt' || op == 'gte') &&
        !_ordered(type))
      _fail();
    return {'op': op, 'columnId': id, 'parameter': name};
  }

  Map<String, Object?> _aggregate(
    Map<String, Object?> a,
    QuerySchemaSnapshot schema,
    Set<String> tables,
    Set<String> availableColumns,
  ) {
    final fn = a['fn'];
    if (fn is! String) _fail();
    const allowed = {
      'countRows',
      'count',
      'countDistinct',
      'sum',
      'average',
      'min',
      'max',
    };
    if (!allowed.contains(fn)) _fail();
    _keys(a, fn == 'countRows' ? {'fn', 'alias'} : {'fn', 'columnId', 'alias'});
    final alias = _string(a['alias']);
    if (alias.length > 128) _fail();
    if (fn == 'countRows') return {'fn': fn, 'alias': alias};
    final id = _string(a['columnId']);
    if (!availableColumns.contains(id)) _fail();
    final type = _columnForScope(id, schema, tables);
    if ((fn == 'sum' || fn == 'average') && !_numeric(type)) _fail();
    if ((fn == 'min' || fn == 'max') && !_ordered(type)) _fail();
    return {'fn': fn, 'columnId': id, 'alias': alias};
  }

  String _columnForScope(
    String id,
    QuerySchemaSnapshot schema,
    Set<String> tables,
  ) {
    final owner = schema.columnTables[id];
    final type = schema.columnTypes[id];
    if (owner == null || type == null || !tables.contains(owner)) _fail();
    return type;
  }

  void _validateScalar(TypedValue v) {
    if (v is DecimalValue &&
        (v.value.length > 256 ||
            !RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$').hasMatch(v.value)))
      _fail();
    if (v is TextValue && v.value.length > 4096) _fail();
  }

  bool _compatible(String t, TypedValue v) => switch (t) {
    'boolean' => v is BooleanValue,
    'integer' => v is IntegerValue,
    'decimal' => v is IntegerValue || v is DecimalValue,
    'text' => v is TextValue,
    'datetime' || 'timestamp' => v is DateTimeValue,
    'date' => v is DateOnlyValue,
    'time' => v is TimeOnlyValue,
    _ => false,
  };
  bool _numeric(String t) => t == 'integer' || t == 'decimal';
  bool _ordered(String t) =>
      _numeric(t) ||
      t == 'text' ||
      t == 'datetime' ||
      t == 'date' ||
      t == 'time';
  void _keys(Map<String, Object?> m, Set<String> expected) {
    if (m.keys.toSet().length != expected.length ||
        !m.keys.toSet().containsAll(expected))
      _fail();
  }

  int? _foldedGroupLimit(Map<String, Object?> node) {
    if (node.containsKey('maxGroups') && node['maxGroups'] is! int) _fail();
    final value = node['maxGroups'];
    final nested = node['input'];
    final child = nested is Map<String, Object?>
        ? _foldedGroupLimit(nested)
        : null;
    if (value == null) return child;
    if (value is! int || child != null) _fail();
    return value;
  }

  List<Object?> _list(Object? v) {
    if (v is! List<Object?> || v.length > maxListItems) _fail();
    return v;
  }

  List<String> _strings(Object? v) => _list(v).map(_string).toList();
  List<Map<String, Object?>> _mapList(Object? v) => _list(v).map(_map).toList();
  Map<String, Object?> _map(Object? v) {
    if (v is! Map<String, Object?>) _fail();
    return v;
  }

  String _string(Object? v) {
    if (v is! String || v.isEmpty) _fail();
    return v;
  }

  Never _fail() =>
      throw const FormatException('Unsupported or invalid relational query.');

  Object? _deepFreeze(Object? value) {
    if (value is Map) {
      final frozen = <String, Object?>{};
      for (final entry in value.entries) {
        if (entry.key is! String) _fail();
        frozen[entry.key as String] = _deepFreeze(entry.value);
      }
      return Map<String, Object?>.unmodifiable(frozen);
    }
    if (value is List) {
      return List<Object?>.unmodifiable(value.map(_deepFreeze));
    }
    return value;
  }
}
