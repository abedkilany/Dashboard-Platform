using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Compiles the bounded single-table R1 SQL Server subset; never accepts SQL text.</summary>
internal sealed class SqlServerQuerySqlBuilder
{
    private readonly SqlServerExecuteRequest _request;
    private readonly IReadOnlyDictionary<string, SqlServerCatalogColumn> _columns;
    private readonly SqlServerQueryPredicateCompiler _predicates;
    private int _limit;
    private int _nodeCount;
    private bool _explicitLimitProvesBound;
    private readonly Dictionary<string, SqlServerQueryOutput> _aggregateOutputs = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> _aggregateExpressions = new(StringComparer.Ordinal);
    private readonly HashSet<string> _aggregateNames = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<string> _groupExpressions = new();

    private SqlServerQuerySqlBuilder(SqlServerExecuteRequest request, IReadOnlyList<SqlServerCatalogColumn> columns)
    {
        _request = request;
        _columns = columns.ToDictionary(column => column.Name, StringComparer.Ordinal);
        _limit = request.PlanLimit;
        _predicates = new SqlServerQueryPredicateCompiler(request.TableId, request.Parameters, columns);
    }

    internal static SqlServerCompiledQuery Compile(
        SqlServerExecuteRequest request, string database, string schema, string table,
        IReadOnlyList<SqlServerCatalogColumn> projection, IReadOnlyList<SqlServerCatalogColumn> allColumns)
    {
        var builder = new SqlServerQuerySqlBuilder(request, allColumns);
        var isAggregate = request.HasAggregate;
        var visible = builder.ValidateNode(request.Ast, 1, out _);
        if (request.Projection.Any(id => !visible.Contains(id))) throw new InvalidDataException();
        var where = new List<string>();
        var node = request.Ast;
        var depth = 0;
        while (node.ValueKind == JsonValueKind.Object && ++depth <= 32)
        {
            var operation = RequiredString(node, "op", 16);
            if (operation == "scan") break;
            if (operation == "aggregate")
            {
                node = node.GetProperty("input");
                continue;
            }
            switch (operation)
            {
                case "project":
                    Exact(node, "op", "input", "columns");
                    break;
                case "filter":
                    Exact(node, "op", "input", "predicate");
                    where.Add(builder._predicates.Predicate(node.GetProperty("predicate"), 1));
                    break;
                case "limit":
                    Exact(node, "op", "input", "count");
                    var count = ReadInt(node.GetProperty("count"), 1, 1000);
                    builder._limit = Math.Min(builder._limit, count);
                    break;
                case "sort":
                    if (depth != 1) throw new InvalidDataException();
                    Exact(node, "op", "input", "keys");
                    break;
                default:
                    throw new NotSupportedException("Relational operation is outside the SQL Server single-table subset.");
            }
            node = node.GetProperty("input");
        }
        if (node.ValueKind != JsonValueKind.Object || RequiredString(node, "op", 16) != "scan")
            throw new InvalidDataException();
        Exact(node, "op", "tableId");
        var order = builder.Order(request.Ast);
        builder._predicates.EnsureAllParametersUsed();
        var outputs = isAggregate
            ? request.Projection.Select(id => builder._aggregateOutputs[id]).ToArray()
            : projection.Select(column => new SqlServerQueryOutput(
                SqlServerCatalogIdentity.ColumnId(request.TableId, column.Name), column.Name,
                SqlServerCatalogReader.LogicalType(column.TypeName), column.Nullable)).ToArray();
        var selected = isAggregate
            ? string.Join(", ", request.Projection.Select(id => builder._aggregateExpressions[id]
                + " AS " + SqlServerCatalogIdentity.QuoteIdentifier(builder._aggregateOutputs[id].Name)))
            : string.Join(", ", projection.Select(column => SqlServerCatalogIdentity.QuoteIdentifier(column.Name)));
        var sql = $"SELECT TOP (@take) {selected} FROM {SqlServerCatalogIdentity.QuoteIdentifier(database)}.{SqlServerCatalogIdentity.QuoteIdentifier(schema)}.{SqlServerCatalogIdentity.QuoteIdentifier(table)}";
        if (where.Count > 0) sql += " WHERE " + string.Join(" AND ", where);
        if (isAggregate && builder._groupExpressions.Count > 0)
            sql += " GROUP BY " + string.Join(", ", builder._groupExpressions);
        if (order.Count > 0) sql += " ORDER BY " + string.Join(", ", order);
        sql += ";";
        var ungroupedAggregate = isAggregate && builder._groupExpressions.Count == 0;
        return new SqlServerCompiledQuery(sql, builder._limit, builder._predicates.Parameters,
            builder._limit == request.PlanLimit && !builder._explicitLimitProvesBound && !ungroupedAggregate, outputs);
    }

    private List<string> Order(JsonElement root)
    {
        var keys = FindSort(root);
        var declared = _request.Order;
        if (declared.ValueKind != JsonValueKind.Array || declared.GetArrayLength() != keys.Count)
            throw new InvalidDataException();
        var result = new List<string>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        for (var index = 0; index < keys.Count; index++)
        {
            var key = keys[index];
            Exact(key, "columnId", "ascending", "nullsFirst");
            var columnId = RequiredString(key, "columnId", 4096);
            if (!seen.Add(columnId)) throw new InvalidDataException();
            var declaredKey = declared[index];
            Exact(declaredKey, "columnId", "ascending");
            if (RequiredString(declaredKey, "columnId", 4096) != RequiredString(key, "columnId", 4096)
                || declaredKey.GetProperty("ascending").GetBoolean() != key.GetProperty("ascending").GetBoolean())
                throw new InvalidDataException();
            string quoted;
            if (_request.HasAggregate)
            {
                if (!_aggregateExpressions.TryGetValue(columnId, out quoted!)) throw new InvalidDataException();
            }
            else
            {
                var column = ResolveColumn(columnId);
                quoted = SqlServerCatalogIdentity.QuoteIdentifier(column.Name);
            }
            var ascending = key.GetProperty("ascending").GetBoolean();
            var nullsFirst = key.GetProperty("nullsFirst").GetBoolean();
            result.Add($"CASE WHEN {quoted} IS NULL THEN {(nullsFirst ? 0 : 1)} ELSE {(nullsFirst ? 1 : 0)} END ASC");
            result.Add($"{quoted} {(ascending ? "ASC" : "DESC")}");
        }
        return result;
    }

    private static List<JsonElement> FindSort(JsonElement node)
    {
        var current = node;
        while (current.ValueKind == JsonValueKind.Object)
        {
            if (RequiredString(current, "op", 16) == "sort")
            {
                var keys = current.GetProperty("keys");
                if (keys.ValueKind != JsonValueKind.Array || keys.GetArrayLength() > 128)
                    throw new InvalidDataException();
                return keys.EnumerateArray().ToList();
            }
            if (!current.TryGetProperty("input", out var next)) break;
            current = next;
        }
        return new List<JsonElement>();
    }

    private HashSet<string> ValidateNode(JsonElement node, int depth, out bool hasLimit)
    {
        if (depth > 32 || ++_nodeCount > 2000 || node.ValueKind != JsonValueKind.Object)
            throw new InvalidDataException();
        var operation = RequiredString(node, "op", 16);
        if (operation == "scan")
        {
            Exact(node, "op", "tableId");
            if (RequiredString(node, "tableId", 4096) != _request.TableId) throw new InvalidDataException();
            hasLimit = false;
            return _columns.Keys.Select(name => SqlServerCatalogIdentity.ColumnId(_request.TableId, name))
                .ToHashSet(StringComparer.Ordinal);
        }
        if (operation == "aggregate")
        {
            Exact(node, "op", "input", "groups", "measures");
            var aggregateInput = ValidateNode(node.GetProperty("input"), depth + 1, out var inputHasLimit);
            if (inputHasLimit) throw new InvalidDataException();
            var groups = node.GetProperty("groups");
            var measures = node.GetProperty("measures");
            if (groups.ValueKind != JsonValueKind.Array || groups.GetArrayLength() > 256 ||
                measures.ValueKind != JsonValueKind.Array || measures.GetArrayLength() is 0 or > 128)
                throw new InvalidDataException();
            foreach (var groupId in groups.EnumerateArray())
            {
                var id = RequiredString(groupId, 4096);
                if (!aggregateInput.Contains(id) || _aggregateOutputs.ContainsKey(id) || !_aggregateNames.Add(ResolveColumn(id).Name)) throw new InvalidDataException();
                var column = ResolveColumn(id);
                var type = SqlServerCatalogReader.LogicalType(column.TypeName);
                var physical = column.TypeName.ToLowerInvariant();
                if (type is "binary" or "number" || type.StartsWith("unsupported:", StringComparison.Ordinal)
                    || physical is "text" or "ntext" or "xml" or "image" or "varbinary(max)") throw new InvalidDataException();
                var quoted = SqlServerCatalogIdentity.QuoteIdentifier(column.Name);
                _aggregateExpressions.Add(id, quoted);
                _aggregateOutputs.Add(id, new SqlServerQueryOutput(id, column.Name, type, column.Nullable));
                _groupExpressions.Add(quoted);
            }
            foreach (var measure in measures.EnumerateArray()) AddAggregate(measure, aggregateInput);
            if (requestProjectionContainsUnknown(_request.Projection, _aggregateOutputs.Keys))
                throw new InvalidDataException();
            hasLimit = false;
            return _aggregateOutputs.Keys.ToHashSet(StringComparer.Ordinal);
        }
        if (!node.TryGetProperty("input", out var input)) throw new InvalidDataException();
        var visible = ValidateNode(input, depth + 1, out var childHasLimit);
        hasLimit = childHasLimit;
        switch (operation)
        {
            case "project":
                Exact(node, "op", "input", "columns");
                var projectColumns = node.GetProperty("columns");
                if (projectColumns.ValueKind != JsonValueKind.Array || projectColumns.GetArrayLength() is 0 or > 256)
                    throw new InvalidDataException();
                var projected = projectColumns.EnumerateArray().Select(value => RequiredString(value, 4096)).ToArray();
                if (projected.Distinct(StringComparer.Ordinal).Count() != projected.Length || projected.Any(id => !visible.Contains(id)))
                    throw new InvalidDataException();
                return projected.ToHashSet(StringComparer.Ordinal);
            case "filter":
                Exact(node, "op", "input", "predicate");
                if (childHasLimit) throw new InvalidDataException();
                foreach (var id in _predicates.PredicateColumns(node.GetProperty("predicate"), 1))
                    if (!visible.Contains(id)) throw new InvalidDataException();
                return visible;
            case "sort":
                Exact(node, "op", "input", "keys");
                if (childHasLimit) throw new InvalidDataException();
                var keys = node.GetProperty("keys");
                if (keys.ValueKind != JsonValueKind.Array || keys.GetArrayLength() is 0 or > 128)
                    throw new InvalidDataException();
                foreach (var key in keys.EnumerateArray())
                {
                    Exact(key, "columnId", "ascending", "nullsFirst");
                    if (!visible.Contains(RequiredString(key, "columnId", 4096)) ||
                        key.GetProperty("ascending").ValueKind is not (JsonValueKind.True or JsonValueKind.False) ||
                        key.GetProperty("nullsFirst").ValueKind is not (JsonValueKind.True or JsonValueKind.False))
                        throw new InvalidDataException();
                }
                return visible;
            case "limit":
                Exact(node, "op", "input", "count");
                var explicitCount = ReadInt(node.GetProperty("count"), 1, 1000);
                _limit = Math.Min(_limit, explicitCount);
                if (explicitCount <= _request.PlanLimit)
                    _explicitLimitProvesBound = true;
                hasLimit = true;
                return visible;
            default:
                throw new NotSupportedException("Relational operation is outside the SQL Server single-table subset.");
        }
    }

    private void AddAggregate(JsonElement measure, HashSet<string> input)
    {
        var fn = RequiredString(measure, "fn", 32);
        var alias = RequiredString(measure, "alias", 128);
        if (alias.Any(char.IsControl)) throw new InvalidDataException();
        string expression;
        string logicalType;
        bool nullable;
        if (fn == "countRows")
        {
            Exact(measure, "fn", "alias");
            expression = "COUNT_BIG(*)";
            logicalType = "integer";
            nullable = false;
        }
        else
        {
            Exact(measure, "fn", "columnId", "alias");
            var columnId = RequiredString(measure, "columnId", 4096);
            if (!input.Contains(columnId)) throw new InvalidDataException();
            var column = ResolveColumn(columnId);
            var type = SqlServerCatalogReader.LogicalType(column.TypeName);
            var quoted = SqlServerCatalogIdentity.QuoteIdentifier(column.Name);
            var physical = column.TypeName.ToLowerInvariant();
            expression = fn switch
            {
                "count" when physical is not ("text" or "ntext" or "xml" or "image") => $"COUNT_BIG({quoted})",
                "countDistinct" when type is not ("binary" or "number") && physical is not ("text" or "ntext" or "xml" or "image") => $"COUNT_BIG(DISTINCT {quoted})",
                "sum" when type == "integer" => $"SUM(CONVERT(bigint, {quoted}))",
                "sum" when type == "decimal" => $"SUM({quoted})",
                "average" when type == "decimal" => $"AVG({quoted})",
                "average" when type == "integer" => $"AVG(CONVERT(decimal(38,0), {quoted}))",
                "min" or "max" when (type is "integer" or "decimal" or "text" or "date" or "datetime") && physical is not ("text" or "ntext" or "xml" or "image" or "uniqueidentifier") => $"{(fn == "min" ? "MIN" : "MAX")}({quoted})",
                _ => throw new NotSupportedException("Aggregate is outside the exact SQL Server output subset."),
            };
            logicalType = fn is "count" or "countDistinct" ? "integer"
                : fn == "average" && type == "integer" ? "decimal" : type;
            nullable = fn is not ("count" or "countDistinct");
        }
        if (_aggregateOutputs.ContainsKey(alias) || !_aggregateNames.Add(alias)) throw new InvalidDataException();
        _aggregateExpressions.Add(alias, expression);
        _aggregateOutputs.Add(alias, new SqlServerQueryOutput(alias, alias, logicalType, nullable));
    }

    private static bool requestProjectionContainsUnknown(IReadOnlyList<string> projection, IEnumerable<string> outputs)
    {
        var valid = outputs.ToHashSet(StringComparer.Ordinal);
        return projection.Any(id => !valid.Contains(id));
    }

    private SqlServerCatalogColumn ResolveColumn(string columnId)
    {
        var name = SqlServerExecuteRequestParser.ParseColumnIdentity(columnId, _request.TableId);
        if (!_columns.TryGetValue(name, out var column)) throw new InvalidDataException();
        return column;
    }

    private static string RequiredString(JsonElement element, string key, int max)
    {
        if (element.ValueKind == JsonValueKind.Object && element.TryGetProperty(key, out var value))
            return RequiredString(value, max);
        throw new InvalidDataException();
    }
    private static string RequiredString(JsonElement value, int max)
    {
        if (value.ValueKind != JsonValueKind.String || string.IsNullOrWhiteSpace(value.GetString()) || value.GetString()!.Length > max) throw new InvalidDataException();
        return value.GetString()!;
    }
    private static int ReadInt(JsonElement value, int min, int max)
    {
        if (!value.TryGetInt32(out var result) || result < min || result > max) throw new InvalidDataException();
        return result;
    }
    private static void Exact(JsonElement element, params string[] keys)
    {
        if (element.ValueKind != JsonValueKind.Object || element.EnumerateObject().Count() != keys.Length
            || keys.Any(key => !element.TryGetProperty(key, out _))) throw new InvalidDataException();
    }
}

internal sealed record SqlServerCompiledQuery(string CommandText, int Limit,
    IReadOnlyList<SqlParameter> Parameters, bool LimitIsPlanCap,
    IReadOnlyList<SqlServerQueryOutput> Outputs);

internal sealed record SqlServerQueryOutput(string Id, string Name, string LogicalType, bool Nullable);
