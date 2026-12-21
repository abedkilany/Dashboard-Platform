import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'relational_plan_validator.dart';

enum SqlDialect { sqlite, postgresql, mysql }

/// Private driver payload. It is built only from a validated AST and schema.
final class CompiledReadQuery {
  const CompiledReadQuery._(this.sql, this.bindings);
  final String sql;
  final List<TypedValue> bindings;
}

/// Compiles only the private allowlisted relational plan. No raw SQL input exists.
final class ParameterizedSqlCompiler {
  const ParameterizedSqlCompiler(this.dialect);
  final SqlDialect dialect;

  CompiledReadQuery compile(
    ValidatedRelationalPlan plan,
    QuerySchemaSnapshot schema,
  ) {
    return _compile(plan, schema);
  }

  /// Production S02 entry point. V1 plans remain available only for the
  /// preserved S01 compatibility surface and cannot cross this boundary.
  CompiledReadQuery compileV2(
    ValidatedRelationalPlan plan,
    QuerySchemaSnapshot schema,
  ) {
    if (plan.astSchemaVersion != 2) _unsupported();
    return _compile(plan, schema);
  }

  CompiledReadQuery _compile(
    ValidatedRelationalPlan plan,
    QuerySchemaSnapshot schema,
  ) {
    if (plan.sourceId != schema.sourceId ||
        plan.schemaRevision != schema.revision ||
        (plan.astSchemaVersion == 2 &&
            (plan.schemaFingerprint == null ||
                plan.schemaFingerprint != schema.fingerprint)) ||
        (schema.physicalTables.isEmpty &&
            schema.physicalTableComponents.isEmpty) ||
        schema.physicalColumns.isEmpty) {
      _unsupported();
    }
    final state = _CompileState(this, plan, schema);
    final relation = state.node(plan.root);
    final selected = <String>[];
    for (final id in plan.projection) {
      final expression = relation.columns[id];
      if (expression == null) _unsupported();
      selected.add('${relation.alias}.${_quote(id)}');
    }
    if (selected.isEmpty) _unsupported();
    var sql = 'SELECT ${selected.join(', ')} FROM ${relation.sql}';
    if (plan.order.isNotEmpty) {
      final keys = _findSortKeys(plan.root);
      if (keys.length != plan.order.length) _unsupported();
      final order = <String>[];
      for (var i = 0; i < plan.order.length; i++) {
        final item = plan.order[i];
        final nullsFirst = keys[i]['nullsFirst'];
        if (!relation.columns.containsKey(item.columnId) ||
            nullsFirst is! bool ||
            keys[i]['columnId'] != item.columnId ||
            keys[i]['ascending'] != item.ascending)
          _unsupported();
        final col = '${relation.alias}.${_quote(item.columnId)}';
        order.add(
          'CASE WHEN $col IS NULL THEN ${nullsFirst ? 0 : 1} ELSE ${nullsFirst ? 1 : 0} END ASC',
        );
        order.add('$col ${item.ascending ? 'ASC' : 'DESC'}');
      }
      sql += ' ORDER BY ${order.join(', ')}';
    }
    final bound = relation.limit == null
        ? plan.limit
        : (plan.limit < relation.limit! ? plan.limit : relation.limit!);
    if (bound < 1) _unsupported();
    sql += ' LIMIT $bound';
    return CompiledReadQuery._(sql, List.unmodifiable(state.bindings));
  }

  List<Map<String, Object?>> _findSortKeys(Map<String, Object?> node) {
    if (node['op'] == 'sort') {
      final raw = node['keys'];
      if (raw is! List<Object?> ||
          raw.any((value) => value is! Map<String, Object?>))
        _unsupported();
      return raw.cast<Map<String, Object?>>();
    }
    for (final key in const ['input', 'left', 'right']) {
      final child = node[key];
      if (child is Map<String, Object?>) {
        final found = _findSortKeys(child);
        if (found.isNotEmpty) return found;
      }
    }
    return const [];
  }

  String _quote(String identifier) {
    if (identifier.isEmpty || identifier.contains('\u0000')) _unsupported();
    return switch (dialect) {
      SqlDialect.mysql => '`${identifier.replaceAll('`', '``')}`',
      SqlDialect.sqlite ||
      SqlDialect.postgresql => '"${identifier.replaceAll('"', '""')}"',
    };
  }

  Never _unsupported() =>
      throw const FormatException('Unsupported read query plan.');
}

final class _Relation {
  const _Relation(this.sql, this.alias, this.columns, this.tables, this.limit);
  final String sql, alias;
  final Map<String, String> columns;
  final Set<String> tables;
  final int? limit;
}

final class _CompileState {
  _CompileState(this.compiler, this.plan, this.schema);
  final ParameterizedSqlCompiler compiler;
  final ValidatedRelationalPlan plan;
  final QuerySchemaSnapshot schema;
  final List<TypedValue> bindings = [];
  int _nextAlias = 0;

  _Relation node(Map<String, Object?> ast) {
    final op = ast['op'];
    if (op is! String) compiler._unsupported();
    switch (op) {
      case 'scan':
        final tableId = ast['tableId'];
        if (tableId is! String) compiler._unsupported();
        final physicalParts = schema.physicalTableComponents[tableId];
        final physical = plan.astSchemaVersion == 2
            ? (physicalParts == null
                  ? null
                  : physicalParts.map(compiler._quote).join('.'))
            : (schema.physicalTables[tableId] == null
                  ? null
                  : compiler._quote(schema.physicalTables[tableId]!));
        if (physical == null) compiler._unsupported();
        final sourceAlias = _alias();
        final outputAlias = _alias();
        final columns = <String, String>{};
        final selections = <String>[];
        for (final entry in schema.columnTables.entries.where(
          (e) => e.value == tableId,
        )) {
          final physicalColumn = schema.physicalColumns[entry.key];
          if (physicalColumn == null) compiler._unsupported();
          selections.add(
            '$sourceAlias.${compiler._quote(physicalColumn)} AS ${compiler._quote(entry.key)}',
          );
          columns[entry.key] = entry.key;
        }
        if (selections.isEmpty) compiler._unsupported();
        return _wrap(
          'SELECT ${selections.join(', ')} FROM $physical AS $sourceAlias',
          outputAlias,
          columns,
          {tableId},
          null,
        );
      case 'project':
        final input = node(_map(ast['input']));
        final ids = _stringList(ast['columns']);
        final alias = _alias();
        final selection = ids
            .map((id) {
              if (!input.columns.containsKey(id)) compiler._unsupported();
              return '${input.alias}.${compiler._quote(id)} AS ${compiler._quote(id)}';
            })
            .join(', ');
        return _wrap(
          'SELECT $selection FROM ${input.sql}',
          alias,
          {for (final id in ids) id: id},
          input.tables,
          input.limit,
        );
      case 'filter':
        final input = node(_map(ast['input']));
        final pred = _predicate(_map(ast['predicate']), input);
        final alias = _alias();
        final select = _selectAll(input);
        return _wrap(
          'SELECT $select FROM ${input.sql} WHERE $pred',
          alias,
          input.columns,
          input.tables,
          input.limit,
        );
      case 'aggregate':
        final input = node(_map(ast['input']));
        final groups = _stringList(ast['groups']);
        final measures = _mapList(ast['measures']);
        final outputs = <String>[];
        for (final id in groups) {
          if (!input.columns.containsKey(id)) compiler._unsupported();
          outputs.add(
            '${input.alias}.${compiler._quote(id)} AS ${compiler._quote(id)}',
          );
        }
        final columns = <String, String>{for (final id in groups) id: id};
        for (final measure in measures) {
          final fn = measure['fn'];
          final aliasName = measure['alias'];
          if (fn is! String || aliasName is! String) compiler._unsupported();
          final aggregate = switch (fn) {
            'countRows' => 'COUNT(*)',
            'count' =>
              'COUNT(${input.alias}.${compiler._quote(_str(measure['columnId']))})',
            'countDistinct' =>
              'COUNT(DISTINCT ${input.alias}.${compiler._quote(_str(measure['columnId']))})',
            'sum' =>
              'SUM(${input.alias}.${compiler._quote(_str(measure['columnId']))})',
            'average' =>
              'AVG(${input.alias}.${compiler._quote(_str(measure['columnId']))})',
            'min' =>
              'MIN(${input.alias}.${compiler._quote(_str(measure['columnId']))})',
            'max' =>
              'MAX(${input.alias}.${compiler._quote(_str(measure['columnId']))})',
            _ => throw const FormatException('Unsupported aggregate.'),
          };
          outputs.add('$aggregate AS ${compiler._quote(aliasName)}');
          columns[aliasName] = aliasName;
        }
        final groupSql = groups.isEmpty
            ? ''
            : ' GROUP BY ${groups.map((id) => '${input.alias}.${compiler._quote(id)}').join(', ')}';
        final alias = _alias();
        return _wrap(
          'SELECT ${outputs.join(', ')} FROM ${input.sql}$groupSql',
          alias,
          columns,
          input.tables,
          input.limit,
        );
      case 'sort':
        final input = node(_map(ast['input']));
        final keys = _mapList(ast['keys']);
        final order = keys
            .map((key) {
              final id = _str(key['columnId']);
              if (!input.columns.containsKey(id)) compiler._unsupported();
              final asc = key['ascending'] as bool;
              // Null ordering syntax differs; use explicit null rank for portability.
              final nullsFirst = key['nullsFirst'] as bool;
              final col = '${input.alias}.${compiler._quote(id)}';
              return 'CASE WHEN $col IS NULL THEN ${nullsFirst ? 0 : 1} ELSE ${nullsFirst ? 1 : 0} END ASC, $col ${asc ? 'ASC' : 'DESC'}';
            })
            .join(', ');
        final alias = _alias();
        return _wrap(
          'SELECT ${_selectAll(input)} FROM ${input.sql} ORDER BY $order',
          alias,
          input.columns,
          input.tables,
          input.limit,
        );
      case 'limit':
        final input = node(_map(ast['input']));
        final count = ast['count'];
        if (count is! int || count < 1) compiler._unsupported();
        final limit = input.limit == null
            ? count
            : (count < input.limit! ? count : input.limit!);
        final alias = _alias();
        return _wrap(
          'SELECT ${_selectAll(input)} FROM ${input.sql} LIMIT $limit',
          alias,
          input.columns,
          input.tables,
          limit,
        );
      case 'join':
        final left = node(_map(ast['left']));
        final right = node(_map(ast['right']));
        final relationId = _str(ast['relationId']);
        final relation = schema.joins[relationId];
        final kind = ast['kind'];
        if (relation == null ||
            (kind != 'inner' && kind != 'left') ||
            !left.tables.contains(relation.leftTable) ||
            !right.tables.contains(relation.rightTable))
          compiler._unsupported();
        final leftId = relation.leftColumn, rightId = relation.rightColumn;
        if (!left.columns.containsKey(leftId) ||
            !right.columns.containsKey(rightId))
          compiler._unsupported();
        final alias = _alias();
        final columns = <String, String>{...left.columns, ...right.columns};
        final join = kind == 'inner' ? 'INNER JOIN' : 'LEFT JOIN';
        final sql =
            'SELECT ${_selectAll(left)}, ${_selectAll(right)} FROM ${left.sql} $join ${right.sql} ON ${left.alias}.${compiler._quote(leftId)} = ${right.alias}.${compiler._quote(rightId)}';
        // A child limit is not a result cap after a fanout join.
        return _wrap(sql, alias, columns, {
          ...left.tables,
          ...right.tables,
        }, null);
      default:
        compiler._unsupported();
    }
  }

  String _predicate(Map<String, Object?> p, _Relation input) {
    final op = p['op'];
    if (op is! String) compiler._unsupported();
    if (op == 'and' || op == 'or') {
      final args = _mapList(p['args']);
      return '(${args.map((arg) => _predicate(arg, input)).join(op == 'and' ? ' AND ' : ' OR ')})';
    }
    if (op == 'not') return '(NOT ${_predicate(_map(p['arg']), input)})';
    final id = _str(p['columnId']);
    if (!input.columns.containsKey(id)) compiler._unsupported();
    final col = '${input.alias}.${compiler._quote(id)}';
    if (op == 'isNull') return '$col IS NULL';
    if (op == 'isNotNull') return '$col IS NOT NULL';
    if (op == 'in') {
      final names = _stringList(p['parameters']);
      final places = names.map((name) => _bind(name)).join(', ');
      return '$col IN ($places)';
    }
    final symbol = switch (op) {
      'eq' => '=',
      'ne' => '<>',
      'lt' => '<',
      'lte' => '<=',
      'gt' => '>',
      'gte' => '>=',
      _ => throw const FormatException('Unsupported predicate.'),
    };
    return '$col $symbol ${_bind(_str(p['parameter']))}';
  }

  String _bind(String name) {
    final value = plan.parameters[name];
    if (value == null) compiler._unsupported();
    bindings.add(value);
    return compiler.dialect == SqlDialect.postgresql
        ? '\$${bindings.length}'
        : '?';
  }

  String _selectAll(_Relation input) => input.columns.keys
      .map(
        (id) =>
            '${input.alias}.${compiler._quote(id)} AS ${compiler._quote(id)}',
      )
      .join(', ');
  _Relation _wrap(
    String select,
    String alias,
    Map<String, String> columns,
    Set<String> tables,
    int? limit,
  ) => _Relation(
    '($select) AS $alias',
    alias,
    Map.unmodifiable(columns),
    Set.unmodifiable(tables),
    limit,
  );
  String _alias() => 'q${_nextAlias++}';
  Map<String, Object?> _map(Object? v) {
    if (v is! Map<String, Object?>) compiler._unsupported();
    return v;
  }

  List<Map<String, Object?>> _mapList(Object? v) =>
      (v as List<Object?>).map(_map).toList();
  List<String> _stringList(Object? v) =>
      (v as List<Object?>).map(_str).toList();
  String _str(Object? v) {
    if (v is! String || v.isEmpty) compiler._unsupported();
    return v;
  }
}
