using System.Text.Json;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Owns the fixed, versioned operation table for the private host.</summary>
internal sealed class HostRegistry
{
    private readonly SqlServerConnectionHostHandler _connection = new();
    private readonly SqlServerCatalogHostHandler _catalog = new();
    private readonly SqlServerPermissionHostHandler _permissions = new();

    internal Task<object> DispatchAsync(
        string requestId,
        string operation,
        JsonElement envelope,
        CancellationToken cancellationToken) => operation switch
    {
        "hello" => Task.FromResult(SqlServerConnectionHostHandler.Success(requestId, new
        {
            protocolVersion = 1,
            host = "sql_server",
        })),
        "connect" => _connection.ConnectAsync(requestId, envelope, cancellationToken),
        "close" => _connection.CloseAsync(requestId, envelope, cancellationToken),
        "listDatabases" => _catalog.ListDatabasesAsync(requestId, envelope, cancellationToken),
        "schema" => _catalog.SchemaAsync(requestId, envelope, cancellationToken),
        "grants" => _permissions.GrantsAsync(requestId, envelope, cancellationToken),
        // D03 owns the approved query AST and its host adapter. Failing closed
        // here keeps the operation name reserved without accepting raw SQL.
        "execute" => Task.FromResult(SqlServerConnectionHostHandler.Failure(
            requestId, "provider_operation_unavailable", false)),
        _ => Task.FromResult(SqlServerConnectionHostHandler.Failure(
            requestId, "operation_unsupported", false)),
    };

    internal static object Failure(string requestId, string code, bool retryable) =>
        SqlServerConnectionHostHandler.Failure(requestId, code, retryable);
}
