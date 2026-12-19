using System;
using System.Collections.Generic;
using System.Data;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using Microsoft.Data.SqlClient;
using System.Data.SqlTypes;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Compiles the bounded single-table R1 SQL Server subset; never accepts SQL text.</summary>
internal sealed class SqlServerQuerySqlBuilder
{
    private readonly SqlServerExecuteRequest _request;
    private readonly IReadOnlyDictionary<string, SqlServerCatalogColumn> _columns;
    private readonly Dictionary<string, JsonElement> _values = new(StringComparer.Ordinal);
    private readonly List<SqlParameter> _parameters = new();
    private readonly HashSet<string> _usedParameters = new(StringComparer.Ordinal);
    private int _parameterIndex;
    private int _limit;
    private int _nodeCount;

    private SqlServerQuerySqlBuilder(SqlServerExecuteRequest request, IReadOnlyList<SqlServerCatalogColumn> columns)
    {
        _request = request;
        _columns = columns.ToDictionary(column => column.Name, StringComparer.Ordinal);
        _limit = request.PlanLimit;
        ReadParameters(request.Parameters);
    }

    internal static SqlServerCompiledQuery Compile(
        SqlServerExecuteRequest request, string database, string schema, string table,
        IReadOnlyList<SqlServerCatalogColumn> projection, IReadOnlyList<SqlServerCatalogColumn> allColumns)
    {
        var builder = new SqlServerQuerySqlBuilder(request, allColumns);
        var visible = builder.ValidateNode(request.Ast, 1, out _);
        if (request.Projection.Any(id => !visible.Contains(id))) throw new InvalidDataException();
        var where = new List<string>();
        var node = request.Ast;
        var depth = 0;
        while (node.ValueKind == JsonValueKind.Object && ++depth <= 32)
        {
            var operation = RequiredString(node, "op", 16);
            if (operation == "scan") break;
            switch (operation)
            {
                case "project":
                    Exact(node, "op", "input", "columns");
                    break;
                case "filter":
                    Exact(node, "op", "input", "predicate");
                    where.Add(builder.Predicate(node.GetProperty("predicate"), 1));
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
        var referenced = builder._usedParameters;
        if (referenced.Count != builder._values.Count || builder._values.Keys.Any(name => !referenced.Contains(name)))
            throw new InvalidDataException();
        var selected = string.Join(", ", projection.Select(column =>
            SqlServerCatalogIdentity.QuoteIdentifier(column.Name)));
        var sql = $"SELECT TOP (@take) {selected} FROM {SqlServerCatalogIdentity.QuoteIdentifier(database)}.{SqlServerCatalogIdentity.QuoteIdentifier(schema)}.{SqlServerCatalogIdentity.QuoteIdentifier(table)}";
        if (where.Count > 0) sql += " WHERE " + string.Join(" AND ", where);
        if (order.Count > 0) sql += " ORDER BY " + string.Join(", ", order);
        sql += ";";
        return new SqlServerCompiledQuery(sql, builder._limit, builder._parameters,
            builder._limit == request.PlanLimit);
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
            var column = ResolveColumn(RequiredString(key, "columnId", 4096));
            if (!seen.Add(RequiredString(key, "columnId", 4096))) throw new InvalidDataException();
            var declaredKey = declared[index];
            Exact(declaredKey, "columnId", "ascending");
            if (RequiredString(declaredKey, "columnId", 4096) != RequiredString(key, "columnId", 4096)
                || declaredKey.GetProperty("ascending").GetBoolean() != key.GetProperty("ascending").GetBoolean())
                throw new InvalidDataException();
            var quoted = SqlServerCatalogIdentity.QuoteIdentifier(column.Name);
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

    private string Predicate(JsonElement predicate, int depth)
    {
        if (depth > 24 || ++_nodeCount > 2000) throw new InvalidDataException();
        var operation = RequiredString(predicate, "op", 16);
        if (operation is "and" or "or")
        {
            Exact(predicate, "op", "args");
            var args = predicate.GetProperty("args");
            if (args.ValueKind != JsonValueKind.Array || args.GetArrayLength() is 0 or > 100)
                throw new InvalidDataException();
            var joiner = operation == "and" ? " AND " : " OR ";
            return "(" + string.Join(joiner, args.EnumerateArray().Select(child => Predicate(child, depth + 1))) + ")";
        }
        if (operation == "not")
        {
            Exact(predicate, "op", "arg");
            return "(NOT " + Predicate(predicate.GetProperty("arg"), depth + 1) + ")";
        }
        var id = RequiredString(predicate, "columnId", 4096);
        var column = ResolveColumn(id);
        var quoted = SqlServerCatalogIdentity.QuoteIdentifier(column.Name);
        var logicalType = SqlServerCatalogReader.LogicalType(column.TypeName);
        if (operation is "isNull" or "isNotNull")
        {
            Exact(predicate, "op", "columnId");
            return quoted + (operation == "isNull" ? " IS NULL" : " IS NOT NULL");
        }
        if (operation == "in")
        {
            Exact(predicate, "op", "columnId", "parameters");
            var names = predicate.GetProperty("parameters");
            if (names.ValueKind != JsonValueKind.Array || names.GetArrayLength() is 0 or > 100)
                throw new InvalidDataException();
            var parameterNames = names.EnumerateArray().Select(name => RequiredString(name, 128)).ToArray();
            if (parameterNames.Distinct(StringComparer.Ordinal).Count() != parameterNames.Length) throw new InvalidDataException();
            return quoted + " IN (" + string.Join(", ", parameterNames.Select(name => Bind(name, column))) + ")";
        }
        Exact(predicate, "op", "columnId", "parameter");
        var symbol = operation switch
        {
            "eq" => "=", "ne" => "<>", "lt" => "<", "lte" => "<=", "gt" => ">", "gte" => ">=",
            _ => throw new NotSupportedException("Predicate operation is not allowed."),
        };
        if ((operation is "lt" or "lte" or "gt" or "gte") &&
            logicalType is not ("integer" or "decimal" or "text" or "date" or "datetime"))
            throw new InvalidDataException();
        return quoted + " " + symbol + " " + Bind(RequiredString(predicate, "parameter", 128), column);
    }

    private string Bind(string name, SqlServerCatalogColumn column)
    {
        if (!_values.TryGetValue(name, out var value))
            throw new InvalidDataException();
        _usedParameters.Add(name);
        var kind = RequiredString(value, "kind", 16);
        var physical = column.TypeName.ToLowerInvariant();
        var parameter = new SqlParameter("@p" + _parameterIndex++, SqlDbType.NVarChar);
        var raw = value.TryGetProperty("value", out var item) ? item : default;
        switch (kind)
        {
            case "boolean" when physical == "bit":
                Exact(value, "kind", "value"); parameter.SqlDbType = SqlDbType.Bit; parameter.Value = raw.GetBoolean(); break;
            case "integer" when physical is "tinyint" or "smallint" or "int" or "bigint":
                Exact(value, "kind", "value");
                if (raw.ValueKind != JsonValueKind.String || !System.Text.RegularExpressions.Regex.IsMatch(raw.GetString()!, "^(0|-?[1-9][0-9]*)$") || !long.TryParse(raw.GetString(), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var integer)) throw new InvalidDataException();
                parameter.SqlDbType = physical switch { "tinyint" => SqlDbType.TinyInt, "smallint" => SqlDbType.SmallInt, "int" => SqlDbType.Int, _ => SqlDbType.BigInt };
                parameter.Value = physical switch { "tinyint" => checked((byte)integer), "smallint" => checked((short)integer), "int" => checked((int)integer), _ => integer }; break;
            case "integer" or "decimal" when physical is "decimal" or "numeric" or "money" or "smallmoney":
                Exact(value, "kind", "value");
                if (raw.ValueKind != JsonValueKind.String || raw.GetString()!.Length > 512 || !System.Text.RegularExpressions.Regex.IsMatch(raw.GetString()!, "^-?(0|[1-9][0-9]*)(\\.[0-9]+)?$")) throw new InvalidDataException();
                var decimalValue = SqlDecimal.Parse(raw.GetString()!);
                if (decimalValue.Precision > 38) throw new InvalidDataException();
                parameter.SqlDbType = SqlDbType.Decimal; parameter.Precision = decimalValue.Precision; parameter.Scale = decimalValue.Scale; parameter.Value = decimalValue; break;
            case "text" when physical is "char" or "nchar" or "varchar" or "nvarchar" or "text" or "ntext" or "uniqueidentifier":
                Exact(value, "kind", "value");
                if (raw.ValueKind != JsonValueKind.String || raw.GetString()!.Length > 4096) throw new InvalidDataException();
                if (physical == "uniqueidentifier")
                {
                    if (!Guid.TryParseExact(raw.GetString(), "D", out var guid)) throw new InvalidDataException();
                    parameter.SqlDbType = SqlDbType.UniqueIdentifier; parameter.Value = guid;
                }
                else { parameter.SqlDbType = SqlDbType.NVarChar; parameter.Size = 4096; parameter.Value = raw.GetString()!; }
                break;
            case "datetime" when physical is "datetime" or "datetime2" or "smalldatetime" or "datetimeoffset":
                Exact(value, "kind", "value");
                if (raw.ValueKind != JsonValueKind.String || !raw.GetString()!.EndsWith('Z') || !DateTimeOffset.TryParse(raw.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var timestamp) || timestamp.Offset != TimeSpan.Zero || timestamp.UtcDateTime.Ticks % 10 != 0) throw new InvalidDataException();
                if (physical == "datetimeoffset") { parameter.SqlDbType = SqlDbType.DateTimeOffset; parameter.Value = timestamp; }
                else { parameter.SqlDbType = SqlDbType.DateTime2; parameter.Value = timestamp.UtcDateTime; }
                break;
            default: throw new InvalidDataException();
        }
        _parameters.Add(parameter);
        return parameter.ParameterName;
    }

    private void ReadParameters(JsonElement parameters)
    {
        if (parameters.ValueKind != JsonValueKind.Array || parameters.GetArrayLength() > 100)
            throw new InvalidDataException();
        foreach (var parameter in parameters.EnumerateArray())
        {
            Exact(parameter, "name", "value");
            var name = RequiredString(parameter, "name", 128);
            var value = parameter.GetProperty("value");
            if (!_values.TryAdd(name, value)) throw new InvalidDataException();
        }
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
                foreach (var id in PredicateColumns(node.GetProperty("predicate"), 1))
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
                _limit = Math.Min(_limit, ReadInt(node.GetProperty("count"), 1, 1000));
                hasLimit = true;
                return visible;
            default:
                throw new NotSupportedException("Relational operation is outside the SQL Server single-table subset.");
        }
    }

    private IEnumerable<string> PredicateColumns(JsonElement predicate, int depth)
    {
        if (depth > 24 || ++_nodeCount > 2000 || predicate.ValueKind != JsonValueKind.Object)
            throw new InvalidDataException();
        var operation = RequiredString(predicate, "op", 16);
        if (operation is "and" or "or")
        {
            Exact(predicate, "op", "args");
            var args = predicate.GetProperty("args");
            if (args.ValueKind != JsonValueKind.Array || args.GetArrayLength() is 0 or > 100)
                throw new InvalidDataException();
            return args.EnumerateArray().SelectMany(child => PredicateColumns(child, depth + 1)).ToArray();
        }
        if (operation == "not")
        {
            Exact(predicate, "op", "arg");
            return PredicateColumns(predicate.GetProperty("arg"), depth + 1);
        }
        return new[] { RequiredString(predicate, "columnId", 4096) };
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
    IReadOnlyList<SqlParameter> Parameters, bool LimitIsPlanCap);
