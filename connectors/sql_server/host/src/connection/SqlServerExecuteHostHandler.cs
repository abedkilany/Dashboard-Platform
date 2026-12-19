using System;
using System.Collections.Generic;
using System.Data;
using System.Data.SqlTypes;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Executes the bounded SQL Server single-table scan/project subset.</summary>
internal sealed class SqlServerExecuteHostHandler
{
    private const int MaximumPageBytes = 900 * 1024;
    private const int MaximumTextChars = 64 * 1024;
    private static readonly Regex OpaqueId = new("^[A-Za-z0-9_-]{1,128}$", RegexOptions.CultureInvariant);

    internal async Task<object> ExecuteAsync(
        string requestId,
        JsonElement envelope,
        CancellationToken cancellationToken)
    {
        SemaphoreSlim? operationGate = null;
        CancellationTokenSource? deadline = null;
        string? issuedCursor = null;
        try
        {
            var request = SqlServerExecuteRequestParser.ReadRequest(requestId, envelope);
            if (request.Cursor is not null && request.Operation != "preview.read")
                return Failure(requestId, "query_cursor_intent_invalid", false);
            deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            deadline.CancelAfter(TimeSpan.FromMilliseconds(request.TimeoutMilliseconds));
            var operationToken = deadline.Token;
            if (!SqlServerHostSessionRegistry.TryGet(
                    request.SessionId, envelope.GetProperty("generation"), out var session))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);

            await session.OperationGate.WaitAsync(operationToken).ConfigureAwait(false);
            operationGate = session.OperationGate;
            if (!SqlServerHostSessionRegistry.TryGet(
                    request.SessionId, envelope.GetProperty("generation"), out var current)
                || !ReferenceEquals(session, current))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);

            var identity = SqlServerExecuteRequestParser.ParseObjectIdentity(request.TableId, session.Generation.SourceId);
            if (!string.Equals(identity.DatabaseId, request.DatabaseId, StringComparison.Ordinal))
                return Failure(requestId, "query_scope_invalid", false);

            var database = identity.DatabaseName;
            var quotedDatabase = SqlServerCatalogIdentity.QuoteIdentifier(database);
            var catalog = await SqlServerCatalogReader.ReadAsync(
                session.Connection, database, quotedDatabase, operationToken).ConfigureAwait(false);
            if (catalog.Revision != request.SchemaRevision
                || !string.Equals(catalog.Fingerprint, request.SchemaFingerprint, StringComparison.Ordinal))
                return Failure(requestId, "schema_revision_changed", false);

            var table = catalog.Objects.SingleOrDefault(item =>
                string.Equals(item.Schema, identity.SchemaName, StringComparison.Ordinal)
                && string.Equals(item.Name, identity.ObjectName, StringComparison.Ordinal));
            if (table is null
                || !string.Equals(
                    SqlServerCatalogIdentity.ObjectId(
                        session.Generation.SourceId, database, table.Schema, table.Name),
                    request.TableId,
                    StringComparison.Ordinal))
                return Failure(requestId, "query_scope_invalid", false);

            var selected = new List<SqlServerCatalogColumn>();
            foreach (var columnId in request.Projection)
            {
                var name = SqlServerExecuteRequestParser.ParseColumnIdentity(columnId, request.TableId);
                var column = table.Columns.SingleOrDefault(item =>
                    string.Equals(item.Name, name, StringComparison.Ordinal));
                if (column is null
                    || !string.Equals(
                        SqlServerCatalogIdentity.ColumnId(request.TableId, column.Name),
                        columnId,
                        StringComparison.Ordinal))
                    return Failure(requestId, "query_projection_invalid", false);
                var logicalType = SqlServerCatalogReader.LogicalType(column.TypeName);
                if (logicalType is not ("boolean" or "integer" or "decimal" or "text" or "binary" or "date" or "datetime"))
                    return Failure(requestId, "query_type_unsupported", false);
                selected.Add(column);
            }

            if (!await HasSelectPermissionAsync(
                    session.Connection, database, table.Schema, table.Name, operationToken)
                .ConfigureAwait(false))
            {
                SqlServerQueryCursorRegistry.RevokeSession(request.SessionId);
                return Failure(requestId, "permission_denied", false);
            }

            var cursorScope = request.CursorBinding;
            IReadOnlyList<IReadOnlyList<object?>> allRows;
            var start = 0;
            var planLimitReached = false;
            if (request.Cursor is not null)
            {
                if (!SqlServerQueryCursorRegistry.TryConsume(request.Cursor, request.SessionId,
                        session.Generation, request.PlanId, cursorScope, out allRows, out start,
                        out planLimitReached))
                    return Failure(requestId, "query_cursor_invalid", false);
            }
            else
            {
                var take = request.PlanLimit + 1;
                var commandText = BuildReadCommand(
                    quotedDatabase, table.Schema, table.Name, selected, take);
                var queryRows = new List<IReadOnlyList<object?>>();
                var estimatedBytes = 0;
                await using (var command = session.Connection.CreateCommand())
                {
                    command.CommandText = commandText;
                    command.CommandTimeout = Math.Clamp(request.TimeoutMilliseconds / 1000, 1, 30);
                    command.Parameters.Add("@take", SqlDbType.Int).Value = take;
                    await using var reader = await command.ExecuteReaderAsync(
                        CommandBehavior.SequentialAccess, operationToken).ConfigureAwait(false);
                    while (await reader.ReadAsync(operationToken).ConfigureAwait(false))
                    {
                        if (queryRows.Count >= take)
                            return Failure(requestId, "query_page_overflow", false);
                        var row = new List<object?>(selected.Count);
                        for (var ordinal = 0; ordinal < selected.Count; ordinal++)
                        {
                            var value = await SqlServerExecuteResultCodec.ReadTypedValueAsync(
                                reader, ordinal, SqlServerCatalogReader.LogicalType(selected[ordinal].TypeName),
                                operationToken).ConfigureAwait(false);
                            estimatedBytes = checked(estimatedBytes + SqlServerExecuteResultCodec.EstimateJsonBytes(value));
                            if (estimatedBytes > request.MaximumBytes || estimatedBytes > MaximumPageBytes)
                                return Failure(requestId, "query_byte_budget_exceeded", false);
                            row.Add(value);
                        }
                        queryRows.Add(row);
                    }
                }
                allRows = queryRows;
            }

            var initialOverflow = request.Cursor is null && allRows.Count > request.PlanLimit;
            planLimitReached |= initialOverflow;
            if (initialOverflow)
                allRows = allRows.Take(request.PlanLimit).ToArray();

            var hasMore = allRows.Count > start + request.PageLimit;
            var pageRows = allRows.Skip(start).Take(request.PageLimit).ToList();

            operationToken.ThrowIfCancellationRequested();
            if (!SqlServerHostSessionRegistry.TryGet(
                    request.SessionId, envelope.GetProperty("generation"), out var after)
                || !ReferenceEquals(session, after))
                return Failure(requestId, "session_unknown", false);
            if (!await HasSelectPermissionAsync(
                    session.Connection, database, table.Schema, table.Name, operationToken)
                .ConfigureAwait(false))
            {
                SqlServerQueryCursorRegistry.RevokeSession(request.SessionId);
                return Failure(requestId, "permission_changed", false);
            }

            var columns = selected.Select((column, index) => new
            {
                id = request.Projection[index],
                name = column.Name,
                logicalType = SqlServerCatalogReader.LogicalType(column.TypeName),
                nullable = column.Nullable,
            }).ToArray();
            var continuation = hasMore
                && request.Operation == "preview.read"
                ? SqlServerQueryCursorRegistry.Issue(request.SessionId, session.Generation,
                    request.PlanId, cursorScope, allRows, start + pageRows.Count, planLimitReached)
                : null;
            issuedCursor = continuation;
            if (hasMore && request.Operation == "preview.read" && continuation is null)
                return Failure(requestId, "query_cursor_capacity", true);
            if (hasMore && request.Operation != "preview.read")
                return Failure(requestId, "query_page_requires_preview", false);
            var result = new
            {
                schemaVersion = 2,
                columns,
                rows = pageRows,
                continuation,
                partial = continuation is not null || planLimitReached,
                warnings = planLimitReached ? new[] { "query_limit_reached" } : Array.Empty<string>(),
            };
            var encoded = JsonSerializer.SerializeToUtf8Bytes(result);
            try
            {
                if (encoded.Length > request.MaximumBytes || encoded.Length > MaximumPageBytes)
                {
                    if (continuation is not null) SqlServerQueryCursorRegistry.RevokeToken(continuation);
                    return Failure(requestId, "query_byte_budget_exceeded", false);
                }
            }
            finally
            {
                System.Security.Cryptography.CryptographicOperations.ZeroMemory(encoded);
            }
            operationToken.ThrowIfCancellationRequested();
            return SqlServerConnectionHostHandler.Success(requestId, result);
        }
        catch (OperationCanceledException)
        {
            if (issuedCursor is not null) SqlServerQueryCursorRegistry.RevokeToken(issuedCursor);
            return Failure(requestId, cancellationToken.IsCancellationRequested
                ? "operation_cancelled" : "operation_timeout", true);
        }
        catch (SqlException)
        {
            if (issuedCursor is not null) SqlServerQueryCursorRegistry.RevokeToken(issuedCursor);
            return Failure(requestId, "query_provider_denied", false);
        }
        catch (Exception)
        {
            if (issuedCursor is not null) SqlServerQueryCursorRegistry.RevokeToken(issuedCursor);
            return Failure(requestId, "query_request_invalid", false);
        }
        finally
        {
            operationGate?.Release();
            deadline?.Dispose();
        }
    }

    private static async Task<bool> HasSelectPermissionAsync(
        SqlConnection connection,
        string database,
        string schema,
        string table,
        CancellationToken cancellationToken)
    {
        var qualified = SqlServerCatalogIdentity.QuoteIdentifier(schema) + "."
            + SqlServerCatalogIdentity.QuoteIdentifier(table);
        await using var command = connection.CreateCommand();
        command.CommandText = $"USE {SqlServerCatalogIdentity.QuoteIdentifier(database)}; SELECT HAS_PERMS_BY_NAME(@objectName, 'OBJECT', 'SELECT');";
        command.Parameters.Add("@objectName", SqlDbType.NVarChar, 776).Value = qualified;
        var result = await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return result is not null && result is not DBNull
            && Convert.ToInt32(result, CultureInfo.InvariantCulture) == 1;
    }

    private static string BuildReadCommand(
        string database,
        string schema,
        string table,
        IReadOnlyList<SqlServerCatalogColumn> columns,
        int take)
    {
        _ = take;
        var projection = string.Join(", ", columns.Select(column =>
            SqlServerCatalogIdentity.QuoteIdentifier(column.Name)));
        return $"SELECT TOP (@take) {projection} FROM {database}.{SqlServerCatalogIdentity.QuoteIdentifier(schema)}.{SqlServerCatalogIdentity.QuoteIdentifier(table)};";
    }

    private static object Failure(string requestId, string code, bool retryable) =>
        SqlServerConnectionHostHandler.Failure(requestId, code, retryable);



}
