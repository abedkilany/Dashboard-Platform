using System;
using System.Collections.Generic;
using System.Data;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Data.SqlTypes;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Validates the R1 predicate subset and creates typed SQL parameters.</summary>
internal sealed class SqlServerQueryPredicateCompiler
{
    private readonly string _tableId;
    private readonly IReadOnlyDictionary<string, SqlServerCatalogColumn> _columns;
    private readonly Dictionary<string, JsonElement> _values = new(StringComparer.Ordinal);
    private readonly List<SqlParameter> _parameters = new();
    private readonly HashSet<string> _usedParameters = new(StringComparer.Ordinal);
    private int _parameterIndex;
    private int _nodeCount;

    internal SqlServerQueryPredicateCompiler(
        string tableId, JsonElement parameters, IReadOnlyList<SqlServerCatalogColumn> columns)
    {
        _tableId = tableId;
        _columns = columns.ToDictionary(column => column.Name, StringComparer.Ordinal);
        ReadParameters(parameters);
    }

    internal IReadOnlyList<SqlParameter> Parameters => _parameters;

    internal void EnsureAllParametersUsed()
    {
        if (_usedParameters.Count != _values.Count ||
            _values.Keys.Any(name => !_usedParameters.Contains(name))) throw new InvalidDataException();
    }

    internal IEnumerable<string> PredicateColumns(JsonElement predicate, int depth)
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

    internal string Predicate(JsonElement predicate, int depth)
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
        var column = ResolveColumn(RequiredString(predicate, "columnId", 4096));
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
            var values = names.EnumerateArray().Select(name => RequiredString(name, 128)).ToArray();
            if (values.Distinct(StringComparer.Ordinal).Count() != values.Length) throw new InvalidDataException();
            return quoted + " IN (" + string.Join(", ", values.Select(name => Bind(name, column))) + ")";
        }
        Exact(predicate, "op", "columnId", "parameter");
        var symbol = operation switch
        {
            "eq" => "=", "ne" => "<>", "lt" => "<", "lte" => "<=", "gt" => ">", "gte" => ">=",
            _ => throw new NotSupportedException("Predicate operation is not allowed."),
        };
        if ((operation is "lt" or "lte" or "gt" or "gte") &&
            logicalType is not ("integer" or "decimal" or "text" or "date" or "time" or "datetime"))
            throw new InvalidDataException();
        return quoted + " " + symbol + " " + Bind(RequiredString(predicate, "parameter", 128), column);
    }

    private string Bind(string name, SqlServerCatalogColumn column)
    {
        if (!_values.TryGetValue(name, out var value)) throw new InvalidDataException();
        _usedParameters.Add(name);
        var physical = column.TypeName.ToLowerInvariant();
        var parameter = new SqlParameter("@p" + _parameterIndex++, SqlDbType.NVarChar);
        var raw = value.TryGetProperty("value", out var item) ? item : default;
        switch (RequiredString(value, "kind", 16))
        {
            case "boolean" when physical == "bit":
                Exact(value, "kind", "value"); parameter.SqlDbType = SqlDbType.Bit; parameter.Value = raw.GetBoolean(); break;
            case "integer" when physical is "tinyint" or "smallint" or "int" or "bigint":
                Exact(value, "kind", "value");
                if (raw.ValueKind != JsonValueKind.String || !Regex.IsMatch(raw.GetString()!, "^(0|-?[1-9][0-9]*)$") || !long.TryParse(raw.GetString(), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var integer)) throw new InvalidDataException();
                parameter.SqlDbType = physical switch { "tinyint" => SqlDbType.TinyInt, "smallint" => SqlDbType.SmallInt, "int" => SqlDbType.Int, _ => SqlDbType.BigInt };
                parameter.Value = physical switch { "tinyint" => checked((byte)integer), "smallint" => checked((short)integer), "int" => checked((int)integer), _ => integer }; break;
            case "integer" or "decimal" when physical is "decimal" or "numeric" or "money" or "smallmoney":
                Exact(value, "kind", "value");
                if (raw.ValueKind != JsonValueKind.String || raw.GetString()!.Length > 512 || !Regex.IsMatch(raw.GetString()!, "^-?(0|[1-9][0-9]*)(\\.[0-9]+)?$")) throw new InvalidDataException();
                var number = SqlDecimal.Parse(raw.GetString()!);
                if (number.Precision > 38) throw new InvalidDataException();
                parameter.SqlDbType = SqlDbType.Decimal; parameter.Precision = number.Precision; parameter.Scale = number.Scale; parameter.Value = number; break;
            case "text" when physical is "char" or "nchar" or "varchar" or "nvarchar" or "uniqueidentifier":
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
            case "date" when physical == "date":
                Exact(value, "kind", "value");
                if (raw.ValueKind != JsonValueKind.String || !DateOnly.TryParseExact(raw.GetString(), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date)) throw new InvalidDataException();
                parameter.SqlDbType = SqlDbType.Date; parameter.Value = date.ToDateTime(TimeOnly.MinValue); break;
            case "time" when physical == "time":
                Exact(value, "kind", "value");
                if (raw.ValueKind != JsonValueKind.String ||
                    !Regex.IsMatch(raw.GetString()!, "^(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\\.[0-9]{1,7})?$") ||
                    !TimeOnly.TryParse(raw.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.None, out var time)) throw new InvalidDataException();
                parameter.SqlDbType = SqlDbType.Time; parameter.Scale = 7; parameter.Value = time; break;
            default: throw new InvalidDataException();
        }
        _parameters.Add(parameter);
        return parameter.ParameterName;
    }

    private void ReadParameters(JsonElement parameters)
    {
        if (parameters.ValueKind != JsonValueKind.Array || parameters.GetArrayLength() > 100) throw new InvalidDataException();
        foreach (var parameter in parameters.EnumerateArray())
        {
            Exact(parameter, "name", "value");
            var name = RequiredString(parameter, "name", 128);
            if (!_values.TryAdd(name, parameter.GetProperty("value"))) throw new InvalidDataException();
        }
    }

    private SqlServerCatalogColumn ResolveColumn(string id)
    {
        var name = SqlServerExecuteRequestParser.ParseColumnIdentity(id, _tableId);
        if (!_columns.TryGetValue(name, out var column)) throw new InvalidDataException();
        return column;
    }
    private static string RequiredString(JsonElement element, string key, int max) =>
        element.ValueKind == JsonValueKind.Object && element.TryGetProperty(key, out var value)
            ? RequiredString(value, max) : throw new InvalidDataException();
    private static string RequiredString(JsonElement value, int max) =>
        value.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(value.GetString()) && value.GetString()!.Length <= max
            ? value.GetString()! : throw new InvalidDataException();
    private static void Exact(JsonElement element, params string[] keys)
    {
        if (element.ValueKind != JsonValueKind.Object || element.EnumerateObject().Count() != keys.Length ||
            keys.Any(key => !element.TryGetProperty(key, out _))) throw new InvalidDataException();
    }
}
