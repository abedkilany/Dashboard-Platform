using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Security.Cryptography;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Parses the narrow, exact SQL Server Execute V2 subset.</summary>
internal static class SqlServerExecuteRequestParser
{
    private const int MaximumPageBytes = 900 * 1024;
    private static readonly Regex OpaqueId = new("^[A-Za-z0-9_-]{1,128}$", RegexOptions.CultureInvariant);

    internal static void ValidatePayload(JsonElement payload)
    {
        _ = ReadPayload(payload);
    }

    internal static SqlServerExecuteRequest ReadRequest(string requestId, JsonElement envelope)
    {
        if (envelope.ValueKind != JsonValueKind.Object
            || envelope.GetProperty("requestId").GetString() != requestId
            || envelope.GetProperty("operation").GetString() != "execute")
            throw new InvalidDataException();
        var generation = envelope.GetProperty("generation");
        var payload = envelope.GetProperty("payload");
        if (HostPayloadValidator.RequiredString(envelope, "requestId", 128) != requestId)
            throw new InvalidDataException();
        _ = SqlServerHostGeneration.Parse(generation);
        return ReadPayload(payload);
    }

    private static SqlServerExecuteRequest ReadPayload(JsonElement payload)
    {
        HostPayloadValidator.RequireExactProperties(payload,
            "sessionId", "planVersion", "planId", "modelRevision", "schema", "ast",
            "parameters", "projection", "order", "limit", "budget", "deadlineUtc",
            "grantScopes", "page");
        var sessionId = HostPayloadValidator.RequiredString(payload, "sessionId", 128);
        if (payload.GetProperty("planVersion").GetInt32() != 2)
            throw new InvalidDataException();
        var planId = HostPayloadValidator.RequiredString(payload, "planId", 128);
        if (!OpaqueId.IsMatch(planId)) throw new InvalidDataException();
        if (!payload.GetProperty("modelRevision").TryGetInt64(out var modelRevision)
            || modelRevision < 0)
            throw new InvalidDataException();

        var schema = payload.GetProperty("schema");
        HostPayloadValidator.RequireExactProperties(schema, "databaseId", "revision", "fingerprint");
        var databaseId = HostPayloadValidator.RequiredString(schema, "databaseId", 4096);
        if (!schema.GetProperty("revision").TryGetInt32(out var schemaRevision) || schemaRevision < 1)
            throw new InvalidDataException();
        var fingerprint = HostPayloadValidator.RequiredString(schema, "fingerprint", 128);
        if (!Regex.IsMatch(fingerprint, "^sha256:[0-9a-f]{64}$", RegexOptions.CultureInvariant))
            throw new InvalidDataException();

        var ast = ParseScanProject(payload.GetProperty("ast"));
        var projection = ReadStringArray(payload.GetProperty("projection"), 256);
        if (projection.Count is 0 or > 256 || projection.Distinct(StringComparer.Ordinal).Count() != projection.Count)
            throw new InvalidDataException();
        if (ast.Projection is not null
            && !ast.Projection.SequenceEqual(projection, StringComparer.Ordinal))
            throw new InvalidDataException();
        if (payload.GetProperty("parameters").ValueKind != JsonValueKind.Array
            || payload.GetProperty("parameters").GetArrayLength() != 0
            || payload.GetProperty("order").ValueKind != JsonValueKind.Array
            || payload.GetProperty("order").GetArrayLength() != 0)
            throw new InvalidDataException();

        var limit = ReadInt(payload.GetProperty("limit"), 1, 1000);
        var budget = payload.GetProperty("budget");
        HostPayloadValidator.RequireExactProperties(budget, "maxRows", "maxBytes", "timeoutMs");
        var maxRows = ReadInt(budget.GetProperty("maxRows"), 1, 1000);
        var maxBytes = ReadInt(budget.GetProperty("maxBytes"), 1, MaximumPageBytes);
        var timeout = ReadInt(budget.GetProperty("timeoutMs"), 1, 30_000);
        if (limit > maxRows) throw new InvalidDataException();
        var deadlineText = HostPayloadValidator.RequiredString(payload, "deadlineUtc", 64);
        if (!DateTimeOffset.TryParse(
                deadlineText, CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var deadline)
            || deadline.Offset != TimeSpan.Zero)
            throw new InvalidDataException();
        var remaining = deadline - DateTimeOffset.UtcNow;
        if (remaining <= TimeSpan.Zero || remaining > TimeSpan.FromMilliseconds(timeout))
            throw new InvalidDataException();

        var grants = payload.GetProperty("grantScopes");
        if (grants.ValueKind != JsonValueKind.Array || grants.GetArrayLength() != 1)
            throw new InvalidDataException();
        var grant = grants[0];
        HostPayloadValidator.RequireExactProperties(grant,
            "resource", "operations", "policyRevision", "grantRevision");
        var resource = grant.GetProperty("resource");
        HostPayloadValidator.RequireExactProperties(resource, "kind", "id");
        if (HostPayloadValidator.RequiredString(resource, "kind", 16) != "table"
            || HostPayloadValidator.RequiredString(resource, "id", 4096) != ast.TableId)
            throw new InvalidDataException();
        var operations = grant.GetProperty("operations");
        if (operations.ValueKind != JsonValueKind.Array || operations.GetArrayLength() != 1
            || operations[0].GetString() != "query.read"
            || !grant.GetProperty("policyRevision").TryGetInt32(out var policyRevision)
            || policyRevision < 1
            || !grant.GetProperty("grantRevision").TryGetInt32(out var grantRevision)
            || grantRevision < 1)
            throw new InvalidDataException();

        var page = payload.GetProperty("page");
        HostPayloadValidator.RequireExactProperties(page, "limit", "cursor");
        var pageLimit = ReadInt(page.GetProperty("limit"), 1, Math.Min(1000, limit));
        string? cursor = null;
        if (page.GetProperty("cursor").ValueKind == JsonValueKind.String)
        {
            cursor = page.GetProperty("cursor").GetString();
            if (cursor is { Length: 0 or > 2048 } || cursor!.Any(char.IsControl))
                throw new InvalidDataException();
        }
        else if (page.GetProperty("cursor").ValueKind != JsonValueKind.Null)
        {
            throw new InvalidDataException();
        }
        var cursorPayload = JsonNode.Parse(payload.GetRawText())!.AsObject();
        cursorPayload["page"]!.AsObject().Remove("cursor");
        cursorPayload.Remove("deadlineUtc");
        var cursorBinding = Convert.ToHexString(SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(cursorPayload)));
        return new SqlServerExecuteRequest(sessionId, planId, databaseId, schemaRevision, fingerprint,
            ast.TableId, projection, limit, maxBytes, Math.Max(1, (int)Math.Ceiling(remaining.TotalMilliseconds)),
            pageLimit, modelRevision, cursor, cursorBinding);
    }

    private static (string TableId, IReadOnlyList<string>? Projection) ParseScanProject(JsonElement ast)
    {
        if (ast.ValueKind != JsonValueKind.Object
            || ast.EnumerateObject().Count() != 2
            || !ast.GetProperty("schemaVersion").TryGetInt32(out var version)
            || version != 2
            || !ast.TryGetProperty("fields", out var fields)
            || fields.ValueKind != JsonValueKind.Object)
            throw new InvalidDataException();
        var node = fields;
        var depth = 0;
        IReadOnlyList<string>? projection = null;
        while (true)
        {
            if (++depth > 8) throw new InvalidDataException();
            var op = HostPayloadValidator.RequiredString(node, "op", 16);
            if (op == "scan")
            {
                HostPayloadValidator.RequireExactProperties(node, "op", "tableId");
                var tableId = HostPayloadValidator.RequiredString(node, "tableId", 4096);
                return (tableId, projection);
            }
            if (op != "project")
                throw new NotSupportedException("Only single-table scan/project is implemented.");
            HostPayloadValidator.RequireExactProperties(node, "op", "input", "columns");
            if (projection is not null) throw new NotSupportedException();
            var columns = ReadStringArray(node.GetProperty("columns"), 256);
            if (columns.Count is 0 or > 256
                || columns.Distinct(StringComparer.Ordinal).Count() != columns.Count)
                throw new InvalidDataException();
            projection = columns;
            node = node.GetProperty("input");
        }
    }

    private static List<string> ReadStringArray(JsonElement array, int maximum)
    {
        if (array.ValueKind != JsonValueKind.Array || array.GetArrayLength() > maximum)
            throw new InvalidDataException();
        var result = new List<string>();
        foreach (var item in array.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String) throw new InvalidDataException();
            var value = item.GetString()!;
            if (string.IsNullOrWhiteSpace(value) || value.Length > 4096 || value.Any(char.IsControl))
                throw new InvalidDataException();
            result.Add(value);
        }
        return result;
    }

    private static int ReadInt(JsonElement value, int minimum, int maximum)
    {
        if (!value.TryGetInt32(out var result) || result < minimum || result > maximum)
            throw new InvalidDataException();
        return result;
    }

    internal static SqlServerObjectIdentity ParseObjectIdentity(string tableId, string sourceId)
    {
        var parts = tableId.Split(':');
        if (parts.Length != 7 || parts[0] != "sqlserver" || parts[1] != "v1" || parts[2] != "object")
            throw new InvalidDataException();
        var source = DecodePart(parts[3], 512);
        var database = DecodePart(parts[4], 128);
        var schema = DecodePart(parts[5], 128);
        var name = DecodePart(parts[6], 128);
        if (!string.Equals(source, sourceId, StringComparison.Ordinal)) throw new InvalidDataException();
        var expected = SqlServerCatalogIdentity.ObjectId(source, database, schema, name);
        if (!string.Equals(expected, tableId, StringComparison.Ordinal)) throw new InvalidDataException();
        return new SqlServerObjectIdentity(
            SqlServerCatalogIdentity.DatabaseId(source, database), database, schema, name);
    }

    internal static string ParseColumnIdentity(string columnId, string tableId)
    {
        var parts = columnId.Split(':');
        if (parts.Length != 5 || parts[0] != "sqlserver" || parts[1] != "v1" || parts[2] != "column")
            throw new InvalidDataException();
        var parent = DecodePart(parts[3], 4096);
        var name = DecodePart(parts[4], 128);
        if (!string.Equals(parent, tableId, StringComparison.Ordinal)
            || !string.Equals(SqlServerCatalogIdentity.ColumnId(tableId, name), columnId, StringComparison.Ordinal))
            throw new InvalidDataException();
        return name;
    }

    private static string DecodePart(string part, int maximum)
    {
        if (part.Length is 0 or > 4096 || part.Any(character =>
                !(character is >= 'A' and <= 'Z' or >= 'a' and <= 'z' or >= '0' and <= '9' or '-' or '_')))
            throw new InvalidDataException();
        var base64 = part.Replace('-', '+').Replace('_', '/').PadRight((part.Length + 3) / 4 * 4, '=');
        var bytes = Convert.FromBase64String(base64);
        if (!string.Equals(Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_'), part, StringComparison.Ordinal))
            throw new InvalidDataException();
        var value = new UTF8Encoding(false, true).GetString(bytes);
        if (string.IsNullOrWhiteSpace(value) || value.Length > maximum || value.Contains('\0'))
            throw new InvalidDataException();
        return value;
    }


}

internal sealed record SqlServerExecuteRequest(
    string SessionId, string PlanId, string DatabaseId, int SchemaRevision,
    string SchemaFingerprint, string TableId, IReadOnlyList<string> Projection,
    int PlanLimit, int MaximumBytes, int TimeoutMilliseconds, int PageLimit, long ModelRevision,
    string? Cursor, string CursorBinding);

internal sealed record SqlServerObjectIdentity(
    string DatabaseId, string DatabaseName, string SchemaName, string ObjectName);
