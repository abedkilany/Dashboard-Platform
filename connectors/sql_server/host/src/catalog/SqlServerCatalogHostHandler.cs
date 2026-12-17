using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Read-only, bounded SQL Server catalog operations for D01 ports.</summary>
internal sealed class SqlServerCatalogHostHandler
{
    private const int MaximumPageSize = 500;

    internal async Task<object> ListDatabasesAsync(
        string requestId,
        JsonElement envelope,
        CancellationToken cancellationToken)
    {
        try
        {
            var generation = envelope.GetProperty("generation");
            var payload = envelope.GetProperty("payload");
            var sessionId = RequiredString(payload, "sessionId", 128);
            var page = ReadPage(payload);
            if (!SqlServerHostSessionRegistry.TryGet(sessionId, generation, out var session))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);
            var items = new List<object>(page.Limit);
            await using var command = session.Connection.CreateCommand();
            command.CommandText = """
                SELECT name, HAS_DBACCESS(name)
                FROM sys.databases
                ORDER BY name
                OFFSET @offset ROWS FETCH NEXT @limit ROWS ONLY;
                """;
            command.Parameters.AddWithValue("@offset", page.Offset);
            command.Parameters.AddWithValue("@limit", page.Limit);
            await using var reader = await command.ExecuteReaderAsync(cancellationToken)
                .ConfigureAwait(false);
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                var name = reader.GetString(0);
                var access = reader.IsDBNull(1) ? (int?)null : reader.GetInt32(1);
                items.Add(new
                {
                    id = SqlServerCatalogIdentity.DatabaseId(session.Generation.SourceId, name),
                    name,
                    providerMetadata = new Dictionary<string, string>
                    {
                        ["visibility"] = access switch
                        {
                            1 => "accessible",
                            0 => "inaccessible",
                            _ => "unknown",
                        },
                    },
                });
            }
            return SqlServerConnectionHostHandler.Success(requestId, new
            {
                items,
                nextCursor = items.Count == page.Limit
                    ? SqlServerCatalogIdentity.Cursor(page.Offset + page.Limit)
                    : null,
            });
        }
        catch (OperationCanceledException)
        {
            return SqlServerConnectionHostHandler.Failure(requestId, "operation_cancelled", true);
        }
        catch (SqlException)
        {
            return SqlServerConnectionHostHandler.Failure(requestId, "catalog_unavailable", true);
        }
        catch (Exception)
        {
            return SqlServerConnectionHostHandler.Failure(requestId, "catalog_request_invalid", false);
        }
    }

    internal async Task<object> SchemaAsync(
        string requestId,
        JsonElement envelope,
        CancellationToken cancellationToken)
    {
        try
        {
            var generation = envelope.GetProperty("generation");
            var payload = envelope.GetProperty("payload");
            var sessionId = RequiredString(payload, "sessionId", 128);
            var databaseId = RequiredString(payload, "databaseId", 4096);
            var page = ReadPage(payload);
            if (!SqlServerHostSessionRegistry.TryGet(sessionId, generation, out var session))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);
            var database = SqlServerCatalogIdentity.ParseDatabaseId(
                databaseId, session.Generation.SourceId);
            var catalog = await SqlServerCatalogReader.ReadAsync(
                session.Connection,
                database,
                SqlServerCatalogIdentity.QuoteIdentifier(database),
                cancellationToken).ConfigureAwait(false);
            var objects = catalog.Objects.Skip(page.Offset).Take(page.Limit).ToArray();
            var tables = objects.Select(item => new
            {
                id = SqlServerCatalogIdentity.ObjectId(
                    session.Generation.SourceId, database, item.Schema, item.Name),
                physicalName = item.Name,
                // Private provider metadata only; D01 SchemaTable has no kind.
                objectKind = item.Kind,
                columns = item.Columns.Select(column => new
                {
                    id = SqlServerCatalogIdentity.ColumnId(
                        SqlServerCatalogIdentity.ObjectId(
                            session.Generation.SourceId, database, item.Schema, item.Name),
                        column.Name),
                    physicalName = column.Name,
                    logicalType = SqlServerCatalogReader.LogicalType(column.TypeName),
                    providerType = column.TypeName,
                    nullable = column.Nullable,
                    precision = column.Precision,
                    scale = column.Scale,
                    ordinal = column.Ordinal,
                }).ToArray(),
            }).ToArray();
            return SqlServerConnectionHostHandler.Success(requestId, new
            {
                sourceId = session.Generation.SourceId,
                databaseId,
                revision = catalog.Revision,
                fingerprint = catalog.Fingerprint,
                tables,
                columns = tables.SelectMany(table => table.columns).ToArray(),
                keys = Array.Empty<object>(),
                nextCursor = page.Offset + objects.Length < catalog.Objects.Count
                    ? SqlServerCatalogIdentity.Cursor(page.Offset + objects.Length)
                    : null,
            });
        }
        catch (OperationCanceledException)
        {
            return SqlServerConnectionHostHandler.Failure(requestId, "operation_cancelled", true);
        }
        catch (SqlException)
        {
            // Do not reveal database/object names or provider error text.
            return SqlServerConnectionHostHandler.Failure(requestId, "catalog_unavailable", true);
        }
        catch (Exception)
        {
            return SqlServerConnectionHostHandler.Failure(requestId, "catalog_request_invalid", false);
        }
    }

    private static (int Offset, int Limit) ReadPage(JsonElement payload)
    {
        var page = payload.GetProperty("page");
        if (!page.TryGetProperty("limit", out var field)
            || !field.TryGetInt32(out var limit)
            || limit < 1 || limit > MaximumPageSize)
            throw new InvalidDataException("Invalid catalog page.");
        var cursor = page.TryGetProperty("cursor", out var value)
            && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
        return (SqlServerCatalogIdentity.ParseCursor(cursor), limit);
    }

    private static string RequiredString(JsonElement value, string name, int maximum)
    {
        if (!value.TryGetProperty(name, out var field)
            || field.ValueKind != JsonValueKind.String)
            throw new InvalidDataException("Invalid catalog request.");
        var text = field.GetString();
        if (string.IsNullOrWhiteSpace(text) || text.Length > maximum)
            throw new InvalidDataException("Invalid catalog request.");
        return text;
    }
}
