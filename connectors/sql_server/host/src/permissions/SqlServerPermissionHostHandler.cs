using System;
using System.Collections.Generic;
using System.Data;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Returns current read grants from SQL Server's permission metadata.</summary>
internal sealed class SqlServerPermissionHostHandler
{
    private static readonly string[] TableReadOperations =
    [
        "preview.read",
        "query.read",
        "import.read",
    ];

    internal async Task<object> GrantsAsync(
        string requestId,
        JsonElement envelope,
        CancellationToken cancellationToken)
    {
        try
        {
            cancellationToken.ThrowIfCancellationRequested();
            var generation = envelope.GetProperty("generation");
            var payload = envelope.GetProperty("payload");
            var sessionId = RequiredString(payload, "sessionId", 128);
            var resource = ReadResource(payload);
            if (!SqlServerHostSessionRegistry.TryGet(sessionId, generation, out var session))
                return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);

            var scope = ResolveSecurable(resource, session.Generation.SourceId);
            await session.OperationGate.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                cancellationToken.ThrowIfCancellationRequested();
                if (!SqlServerHostSessionRegistry.TryGet(sessionId, generation, out var current)
                    || !ReferenceEquals(session, current))
                    return SqlServerConnectionHostHandler.Failure(requestId, "session_unknown", false);
                var observedAt = DateTimeOffset.UtcNow;
                var grants = await ReadPermissionsAsync(session.Connection, scope, cancellationToken)
                    .ConfigureAwait(false);
                cancellationToken.ThrowIfCancellationRequested();
                var operations = ReadOperations(scope.Kind, grants);
                var evidence = operations.Select(item => new
                {
                    kind = "grant:" + item.Operation,
                    reference = EvidenceReference(resource, item.Operation, item.State),
                    observedAt = observedAt.ToString("O"),
                }).ToList();

                foreach (var providerPermission in grants.ProviderPermissions)
                {
                    var operation = ProviderOperation(providerPermission);
                    if (operations.Any(item => item.Operation == operation)) continue;
                    operations.Add(new GrantOperation(operation, "granted"));
                    evidence.Add(new
                    {
                        kind = "grant:" + operation,
                        reference = EvidenceReference(resource, operation, "granted"),
                        observedAt = observedAt.ToString("O"),
                    });
                }

                return SqlServerConnectionHostHandler.Success(requestId, new
                {
                    schemaVersion = 1,
                    resource = new { kind = resource.Kind, id = resource.Id },
                    operations = operations.Select(item => new
                    {
                        operation = item.Operation,
                        state = item.State,
                    }).ToArray(),
                    evidence = evidence.ToArray(),
                });
            }
            finally
            {
                session.OperationGate.Release();
            }
        }
        catch (OperationCanceledException)
        {
            return SqlServerConnectionHostHandler.Failure(requestId, "operation_cancelled", true);
        }
        catch (SqlException)
        {
            return UnknownResponse(requestId, envelope);
        }
        catch (Exception)
        {
            return SqlServerConnectionHostHandler.Failure(requestId, "permission_request_invalid", false);
        }
    }

    private static List<GrantOperation> ReadOperations(string resourceKind, ProviderPermissions grants)
    {
        var result = new List<GrantOperation>();
        if (resourceKind == "source")
        {
            result.Add(new GrantOperation("catalog.read", State(grants.SourceCatalogRead)));
        }
        else if (resourceKind == "database")
        {
            var state = grants.DatabaseAccessible switch
            {
                false => "denied",
                true when grants.DatabaseCatalogRead == true => "granted",
                true when grants.DatabaseCatalogRead == false => "unknown",
                _ => "unknown",
            };
            result.Add(new GrantOperation("catalog.read", state));
        }
        else
        {
            var state = State(grants.ObjectSelect);
            result.AddRange(TableReadOperations.Select(operation => new GrantOperation(operation, state)));
        }
        return result;
    }

    private static async Task<ProviderPermissions> ReadPermissionsAsync(
        SqlConnection connection,
        ResolvedScope scope,
        CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.CommandTimeout = 5;
        command.CommandType = CommandType.Text;
        if (scope.Kind == "source")
        {
            command.CommandText = """
                SELECT HAS_PERMS_BY_NAME(NULL, 'SERVER', 'VIEW ANY DATABASE');
                SELECT permission_name FROM sys.fn_my_permissions(NULL, 'SERVER');
                """;
            var sourceRead = await ReadNullableBitAsync(command, cancellationToken).ConfigureAwait(false);
            var providerPermissions = await ReadPermissionNamesAsync(command, cancellationToken)
                .ConfigureAwait(false);
            return new ProviderPermissions(SourceCatalogRead: sourceRead,
                DatabaseAccessible: null, DatabaseCatalogRead: null, ObjectSelect: null,
                ProviderPermissions: providerPermissions);
        }

        if (scope.Kind == "database")
        {
            command.CommandText = """
                SELECT HAS_DBACCESS(@database),
                       HAS_PERMS_BY_NAME(@database, 'DATABASE', 'VIEW DEFINITION');
                SELECT permission_name FROM sys.fn_my_permissions(@database, 'DATABASE');
                """;
            command.Parameters.Add(new SqlParameter("@database", SqlDbType.NVarChar, 128)
            {
                Value = scope.DatabaseName!,
            });
            await using var reader = await command.ExecuteReaderAsync(cancellationToken)
                .ConfigureAwait(false);
            if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
                throw new InvalidDataException("Permission metadata was unavailable.");
            bool? accessible = reader.IsDBNull(0) ? null : reader.GetInt32(0) == 1;
            bool? catalogRead = reader.IsDBNull(1) ? null : reader.GetInt32(1) == 1;
            var permissions = await NextPermissionNamesAsync(reader, cancellationToken)
                .ConfigureAwait(false);
            return new ProviderPermissions(null, accessible, catalogRead, null, permissions);
        }

        command.CommandText = """
            SELECT HAS_PERMS_BY_NAME(@object, 'OBJECT', 'SELECT');
            SELECT permission_name FROM sys.fn_my_permissions(@object, 'OBJECT');
            """;
        command.Parameters.Add(new SqlParameter("@object", SqlDbType.NVarChar, 776)
        {
            Value = scope.ObjectName!,
        });
        var objectSelect = await ReadNullableBitAsync(command, cancellationToken).ConfigureAwait(false);
        var objectPermissions = await ReadPermissionNamesAsync(command, cancellationToken)
            .ConfigureAwait(false);
        return new ProviderPermissions(null, null, null, objectSelect, objectPermissions);
    }

    private static async Task<bool?> ReadNullableBitAsync(
        SqlCommand command,
        CancellationToken cancellationToken)
    {
        await using var reader = await command.ExecuteReaderAsync(cancellationToken)
            .ConfigureAwait(false);
        if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false) || reader.IsDBNull(0))
            return null;
        var value = reader.GetInt32(0);
        return value switch { 0 => false, 1 => true, _ => null };
    }

    private static async Task<IReadOnlyList<string>> ReadPermissionNamesAsync(
        SqlCommand command,
        CancellationToken cancellationToken)
    {
        await using var reader = await command.ExecuteReaderAsync(cancellationToken)
            .ConfigureAwait(false);
        return await ReadPermissionNamesAsync(reader, cancellationToken).ConfigureAwait(false);
    }

    private static async Task<IReadOnlyList<string>> ReadPermissionNamesAsync(
        SqlDataReader reader,
        CancellationToken cancellationToken)
    {
        if (!await reader.NextResultAsync(cancellationToken).ConfigureAwait(false)) return [];
        return await NextPermissionNamesAsync(reader, cancellationToken).ConfigureAwait(false);
    }

    private static async Task<IReadOnlyList<string>> NextPermissionNamesAsync(
        SqlDataReader reader,
        CancellationToken cancellationToken)
    {
        var values = new List<string>();
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            if (reader.IsDBNull(0)) continue;
            var permission = reader.GetString(0);
            if (permission.Length is > 0 and <= 128) values.Add(permission);
            if (values.Count > 256) throw new InvalidDataException("Permission metadata exceeded its cap.");
        }
        return values;
    }

    private static object UnknownResponse(string requestId, JsonElement envelope)
    {
        try
        {
            var payload = envelope.GetProperty("payload");
            var resource = ReadResource(payload);
            var observedAt = DateTimeOffset.UtcNow.ToString("O");
            var operations = resource.Kind == "table"
                ? TableReadOperations.Select(operation => new GrantOperation(operation, "unknown")).ToList()
                : new List<GrantOperation> { new("catalog.read", "unknown") };
            var evidence = operations.Select(item => new
            {
                kind = "grant:" + item.Operation,
                reference = EvidenceReference(resource, item.Operation, "unknown"),
                observedAt,
            }).ToArray();
            return SqlServerConnectionHostHandler.Success(requestId, new
            {
                schemaVersion = 1,
                resource = new { kind = resource.Kind, id = resource.Id },
                operations = operations.Select(item => new { operation = item.Operation, state = item.State }).ToArray(),
                evidence,
            });
        }
        catch (Exception)
        {
            return SqlServerConnectionHostHandler.Failure(requestId, "permission_unavailable", true);
        }
    }

    private static ResourceScope ReadResource(JsonElement payload)
    {
        var resource = payload.GetProperty("resource");
        var kind = RequiredString(resource, "kind", 16);
        var id = RequiredString(resource, "id", 4096);
        if (kind is not ("source" or "database" or "table"))
            throw new InvalidDataException("Invalid permission resource.");
        return new ResourceScope(kind, id);
    }

    private static ResolvedScope ResolveSecurable(ResourceScope resource, string sourceId)
    {
        if (resource.Kind == "source")
        {
            if (!StringComparer.Ordinal.Equals(resource.Id, sourceId))
                throw new InvalidDataException("Permission source does not match this session.");
            return new ResolvedScope("source", null, null);
        }

        if (resource.Kind == "database")
        {
            var database = SqlServerCatalogIdentity.ParseDatabaseId(resource.Id, sourceId);
            return new ResolvedScope("database", database, null);
        }

        var objectParts = ParseObjectId(resource.Id, sourceId);
        var name = string.Join('.', objectParts.Select(SqlServerCatalogIdentity.QuoteIdentifier));
        return new ResolvedScope("table", null, name);
    }

    internal static string[] ParseObjectId(string value, string sourceId)
    {
        var prefix = "sqlserver:v1:object:" + Part(sourceId) + ":";
        if (!value.StartsWith(prefix, StringComparison.Ordinal))
            throw new InvalidDataException("Invalid table identity.");
        var components = value[prefix.Length..].Split(':');
        if (components.Length != 3) throw new InvalidDataException("Invalid table identity.");
        return components.Select(DecodePart).ToArray();
    }

    private static string DecodePart(string value)
    {
        if (value.Length is < 1 or > 1024 || value.Any(c => !(char.IsAsciiLetterOrDigit(c) || c is '-' or '_')))
            throw new InvalidDataException("Invalid table identity.");
        var bytes = Convert.FromBase64String(value.Replace('-', '+').Replace('_', '/')
            .PadRight((value.Length + 3) / 4 * 4, '='));
        var text = new UTF8Encoding(false, true).GetString(bytes);
        if (string.IsNullOrWhiteSpace(text) || text.Length > 128 || text.Contains('\0'))
            throw new InvalidDataException("Invalid table identity.");
        return text;
    }

    private static string Part(string value) => Convert.ToBase64String(Encoding.UTF8.GetBytes(value))
        .TrimEnd('=').Replace('+', '-').Replace('/', '_');

    private static string ProviderOperation(string permission)
    {
        var safe = new string(permission.ToLowerInvariant()
            .Where(char.IsAsciiLetterOrDigit)
            .Take(48).ToArray());
        return "sqlserver.permission." + safe;
    }

    private static string EvidenceReference(ResourceScope resource, string operation, string state)
    {
        var bytes = SHA256.HashData(Encoding.UTF8.GetBytes(
            resource.Kind + "\0" + resource.Id + "\0" + operation + "\0" + state));
        return "sqlserver:" + Convert.ToHexString(bytes.AsSpan(0, 20)).ToLowerInvariant();
    }

    private static string State(bool? value) => value switch
    {
        true => "granted",
        false => "denied",
        _ => "unknown",
    };

    private static string RequiredString(JsonElement value, string key, int maximum)
    {
        if (!value.TryGetProperty(key, out var item) || item.ValueKind != JsonValueKind.String)
            throw new InvalidDataException("Invalid permission request.");
        var text = item.GetString();
        if (string.IsNullOrWhiteSpace(text) || text.Length > maximum || text.Contains('\0'))
            throw new InvalidDataException("Invalid permission request.");
        return text;
    }

    private sealed record ResourceScope(string Kind, string Id);
    private sealed record ResolvedScope(string Kind, string? DatabaseName, string? ObjectName);
    private sealed record GrantOperation(string Operation, string State);
    private sealed record ProviderPermissions(
        bool? SourceCatalogRead,
        bool? DatabaseAccessible,
        bool? DatabaseCatalogRead,
        bool? ObjectSelect,
        IReadOnlyList<string> ProviderPermissions);
}
