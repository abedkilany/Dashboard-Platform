using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Read-only, bounded SQL Server catalog operations.</summary>
internal sealed class SqlServerCatalogHostHandler
{
    private const int MaximumPageSize = 500;
    private const int MaximumDatabases = 4_096;
    private const int MaximumDatabaseMetadataBytes = 1 * 1024 * 1024;
    private const int MaximumDatabaseSnapshotBytes = 2 * 1024 * 1024;
    private const int MaximumPagePayloadBytes = 900 * 1024;

    internal async Task<object> ListDatabasesAsync(
        string requestId,
        JsonElement envelope,
        CancellationToken cancellationToken)
    {
        SemaphoreSlim? operationGate = null;
        try
        {
            var generation = envelope.GetProperty("generation");
            var payload = envelope.GetProperty("payload");
            var sessionId = RequiredString(payload, "sessionId", 128);
            var page = ReadPage(payload);
            if (!SqlServerHostSessionRegistry.TryGet(sessionId, generation, out var session))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);

            await session.OperationGate.WaitAsync(cancellationToken).ConfigureAwait(false);
            operationGate = session.OperationGate;
            if (!SqlServerHostSessionRegistry.TryGet(sessionId, generation, out var current)
                || !ReferenceEquals(session, current))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);

            if (!await SqlServerPermissionHostHandler.CanReadCatalogAsync(
                session.Connection, "source", session.Generation.SourceId,
                session.Generation.SourceId, cancellationToken).ConfigureAwait(false))
                return SqlServerConnectionHostHandler.Failure(requestId, "catalog_unavailable", false);

            var snapshot = await ReadDatabaseSnapshotAsync(
                session.Connection, cancellationToken).ConfigureAwait(false);
            if (!await SqlServerPermissionHostHandler.CanReadCatalogAsync(
                session.Connection, "source", session.Generation.SourceId,
                session.Generation.SourceId, cancellationToken).ConfigureAwait(false))
                return SqlServerConnectionHostHandler.Failure(requestId, "catalog_unavailable", false);
            var offset = ResolveOffset(
                page.Cursor, sessionId, generation, "listDatabases", "databases",
                snapshot.Fingerprint, page.Limit);
            if (offset > snapshot.Items.Count)
                throw new InvalidDataException("Invalid catalog continuation.");

            var items = snapshot.Items.Skip(offset).Take(page.Limit).Select(item => new
            {
                id = SqlServerCatalogIdentity.DatabaseId(session.Generation.SourceId, item.Name),
                name = item.Name,
                providerMetadata = new Dictionary<string, string>
                {
                    ["visibility"] = item.Visibility,
                },
            }).ToArray();
            var nextOffset = offset + items.Length;
            var nextCursor = nextOffset < snapshot.Items.Count
                ? SqlServerCatalogCursorRegistry.Create(
                    sessionId, generation, "listDatabases", "databases",
                    snapshot.Fingerprint, page.Limit, nextOffset)
                : null;
            var result = new { items, nextCursor };
            EnsurePagePayloadBounded(result);
            return SqlServerConnectionHostHandler.Success(requestId, result);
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
        finally
        {
            operationGate?.Release();
        }
    }

    internal async Task<object> SchemaAsync(
        string requestId,
        JsonElement envelope,
        CancellationToken cancellationToken)
    {
        SemaphoreSlim? operationGate = null;
        try
        {
            var generation = envelope.GetProperty("generation");
            var payload = envelope.GetProperty("payload");
            var sessionId = RequiredString(payload, "sessionId", 128);
            var databaseId = RequiredString(payload, "databaseId", 4096);
            var page = ReadPage(payload);
            if (!SqlServerHostSessionRegistry.TryGet(sessionId, generation, out var session))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);

            await session.OperationGate.WaitAsync(cancellationToken).ConfigureAwait(false);
            operationGate = session.OperationGate;
            if (!SqlServerHostSessionRegistry.TryGet(sessionId, generation, out var current)
                || !ReferenceEquals(session, current))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);

            var database = SqlServerCatalogIdentity.ParseDatabaseId(
                databaseId, session.Generation.SourceId);
            if (!await SqlServerPermissionHostHandler.CanReadCatalogAsync(
                session.Connection, "database", databaseId,
                session.Generation.SourceId, cancellationToken).ConfigureAwait(false))
                return SqlServerConnectionHostHandler.Failure(requestId, "catalog_unavailable", false);
            var catalog = await SqlServerCatalogReader.ReadAsync(
                session.Connection,
                database,
                SqlServerCatalogIdentity.QuoteIdentifier(database),
                cancellationToken).ConfigureAwait(false);
            if (!await SqlServerPermissionHostHandler.CanReadCatalogAsync(
                session.Connection, "database", databaseId,
                session.Generation.SourceId, cancellationToken).ConfigureAwait(false))
                return SqlServerConnectionHostHandler.Failure(requestId, "catalog_unavailable", false);
            var offset = ResolveOffset(
                page.Cursor, sessionId, generation, "schema", databaseId,
                catalog.Fingerprint, page.Limit);
            if (offset > catalog.Objects.Count)
                throw new InvalidDataException("Invalid catalog continuation.");

            var objects = catalog.Objects.Skip(offset).Take(page.Limit).ToArray();
            var tables = objects.Select(item =>
            {
                var id = SqlServerCatalogIdentity.ObjectId(
                    session.Generation.SourceId, database, item.Schema, item.Name);
                return new
                {
                    id,
                    physicalName = item.Name,
                    catalogName = database,
                    schemaName = item.Schema,
                    objectKind = item.Kind,
                    columns = item.Columns.Select(column => new
                    {
                        id = SqlServerCatalogIdentity.ColumnId(id, column.Name),
                        physicalName = column.Name,
                        logicalType = SqlServerCatalogReader.LogicalType(column.TypeName),
                        providerType = column.TypeName,
                        nullable = column.Nullable,
                        precision = column.Precision,
                        scale = column.Scale,
                        ordinal = column.Ordinal,
                    }).ToArray(),
                };
            }).ToArray();
            var nextOffset = offset + objects.Length;
            var nextCursor = nextOffset < catalog.Objects.Count
                ? SqlServerCatalogCursorRegistry.Create(
                    sessionId, generation, "schema", databaseId,
                    catalog.Fingerprint, page.Limit, nextOffset)
                : null;
            var result = new
            {
                schemaVersion = 2,
                sourceId = session.Generation.SourceId,
                databaseId,
                revision = catalog.Revision,
                fingerprint = catalog.Fingerprint,
                visibility = "authorizedSubset",
                tables,
                columns = tables.SelectMany(table => table.columns).ToArray(),
                keys = Array.Empty<object>(),
                nextCursor,
            };
            EnsurePagePayloadBounded(result);
            return SqlServerConnectionHostHandler.Success(requestId, result);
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
        finally
        {
            operationGate?.Release();
        }
    }

    private static async Task<DatabaseSnapshot> ReadDatabaseSnapshotAsync(
        SqlConnection connection,
        CancellationToken cancellationToken)
    {
        var items = new List<DatabaseItem>();
        var metadataBytes = 0;
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT name, HAS_DBACCESS(name) FROM sys.databases ORDER BY name;";
        await using var reader = await command.ExecuteReaderAsync(cancellationToken)
            .ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            if (items.Count >= MaximumDatabases)
                throw new InvalidDataException("Database catalog cap exceeded.");
            var name = reader.GetString(0);
            var size = checked(name.Length * 4);
            if (size > MaximumDatabaseMetadataBytes - metadataBytes)
                throw new InvalidDataException("Database metadata byte cap exceeded.");
            metadataBytes += size;
            var access = reader.IsDBNull(1) ? (int?)null : reader.GetInt32(1);
            items.Add(new DatabaseItem(name, access switch
            {
                1 => "accessible",
                0 => "inaccessible",
                _ => "unknown",
            }));
        }

        var bytes = JsonSerializer.SerializeToUtf8Bytes(items);
        if (bytes.Length > MaximumDatabaseSnapshotBytes)
            throw new InvalidDataException("Database snapshot byte cap exceeded.");
        var fingerprint = "sha256:" + Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
        return new DatabaseSnapshot(items, fingerprint);
    }

    private static int ResolveOffset(
        string? cursor,
        string sessionId,
        JsonElement generation,
        string operation,
        string resourceId,
        string fingerprint,
        int pageLimit)
    {
        if (cursor is null) return 0;
        if (!SqlServerCatalogCursorRegistry.TryResolve(
            cursor, sessionId, generation, operation, resourceId, fingerprint,
            pageLimit, out var offset))
            throw new InvalidDataException("Invalid or stale catalog continuation.");
        return offset;
    }

    private static (string? Cursor, int Limit) ReadPage(JsonElement payload)
    {
        var page = payload.GetProperty("page");
        if (!page.TryGetProperty("limit", out var field)
            || !field.TryGetInt32(out var limit)
            || limit < 1 || limit > MaximumPageSize)
            throw new InvalidDataException("Invalid catalog page.");
        string? cursor = null;
        if (page.TryGetProperty("cursor", out var value))
        {
            if (value.ValueKind != JsonValueKind.Null && value.ValueKind != JsonValueKind.String)
                throw new InvalidDataException("Invalid catalog cursor.");
            cursor = value.ValueKind == JsonValueKind.String ? value.GetString() : null;
            if (cursor is { Length: 0 or > 2048 })
                throw new InvalidDataException("Invalid catalog cursor.");
        }
        return (cursor, limit);
    }

    private static string RequiredString(JsonElement value, string name, int maximum)
    {
        if (!value.TryGetProperty(name, out var field)
            || field.ValueKind != JsonValueKind.String)
            throw new InvalidDataException("Invalid catalog request.");
        var text = field.GetString();
        if (string.IsNullOrWhiteSpace(text) || text.Length > maximum || text.Any(char.IsControl))
            throw new InvalidDataException("Invalid catalog request.");
        return text;
    }

    private static void EnsurePagePayloadBounded<T>(T payload)
    {
        if (JsonSerializer.SerializeToUtf8Bytes(payload).Length > MaximumPagePayloadBytes)
            throw new InvalidDataException("Catalog page byte cap exceeded.");
    }

    private sealed record DatabaseItem(string Name, string Visibility);
    private sealed record DatabaseSnapshot(IReadOnlyList<DatabaseItem> Items, string Fingerprint);
}
