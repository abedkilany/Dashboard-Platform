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
internal sealed partial class SqlServerPermissionHostHandler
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

}
