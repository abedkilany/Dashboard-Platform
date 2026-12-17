using System.Text;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Handles SQL Server connect and close frames only; it accepts no SQL.</summary>
public sealed class SqlServerConnectionHostHandler
{
    public async Task<object> ConnectAsync(
        string requestId,
        JsonElement envelope,
        CancellationToken cancellationToken)
    {
        SqlConnection? connection = null;
        byte[]? credentialBytes = null;
        try
        {
            var generation = SqlServerHostGeneration.Parse(
                envelope.GetProperty("generation"));
            var payload = envelope.GetProperty("payload");
            var host = RequiredString(payload, "host", 253);
            if (host.Any(char.IsControl) || host.IndexOfAny(new[] { ';', ',', '/', '\\', '@' }) >= 0)
                return Failure(requestId, "profile_invalid", false);
            var port = RequiredInt(payload, "port", 1, 65535);
            var authMode = RequiredString(payload, "authMode", 32);
            var database = OptionalString(payload, "database", 128);
            var encrypt = RequiredBool(payload, "encrypt");
            if (!encrypt) return Failure(requestId, "tls_required", false);

            var builder = new SqlConnectionStringBuilder
            {
                DataSource = $"tcp:{host},{port}",
                InitialCatalog = database ?? string.Empty,
                Encrypt = true,
                TrustServerCertificate = false,
                ConnectTimeout = 15,
                ApplicationName = "Dashboard Platform",
                PersistSecurityInfo = false,
                Pooling = false,
            };

            if (authMode == "sqlPassword")
            {
                var username = RequiredString(payload, "username", 256);
                var encoded = RequiredString(payload, "credentialBytesBase64", 24 * 1024);
                credentialBytes = Convert.FromBase64String(encoded);
                if (credentialBytes.Length is 0 or > 16 * 1024)
                    return Failure(requestId, "credentials_invalid", false);
                var password = new UTF8Encoding(false, true).GetString(credentialBytes);
                builder.UserID = username;
                builder.Password = password;
                password = string.Empty;
                encoded = string.Empty;
            }
            else if (authMode == "windowsIntegrated")
            {
                if (!OperatingSystem.IsWindows())
                    return Failure(requestId, "auth_mode_unsupported", false);
                builder.IntegratedSecurity = true;
            }
            else
            {
                return Failure(requestId, "auth_mode_unsupported", false);
            }

            // The TLS exception remains disabled until the architect freezes a
            // shared consent/audit hook. Never accept a profile boolean here.
            if (payload.TryGetProperty("trustServerCertificate", out var trust)
                && trust.ValueKind == JsonValueKind.True)
                return Failure(requestId, "tls_consent_unavailable", false);

            connection = new SqlConnection(builder.ConnectionString);
            await connection.OpenAsync(cancellationToken).ConfigureAwait(false);
            var identity = await ReadIdentityAsync(connection, cancellationToken)
                .ConfigureAwait(false);
            var sessionId = Guid.NewGuid().ToString("N");
            SqlServerHostSessionRegistry.Add(sessionId, connection, generation);
            connection = null;
            return Success(requestId, new Dictionary<string, object?>
            {
                ["sessionId"] = sessionId,
                ["sourceId"] = generation.SourceId,
                ["identityScope"] = identity,
                ["capabilities"] = new[] { "sql.read", "catalog.read", "grants.read" },
            });
        }
        catch (SqlException exception) when (exception.Number == 18456)
        {
            return Failure(requestId, "authentication_denied", false);
        }
        catch (SqlException exception) when (exception.Number == -2)
        {
            return Failure(requestId, "connection_timeout", true);
        }
        catch (OperationCanceledException)
        {
            return Failure(requestId, "operation_cancelled", true);
        }
        catch (Exception)
        {
            // Provider messages can contain server, database and identity data.
            return Failure(requestId, "provider_unavailable", true);
        }
        finally
        {
            if (credentialBytes is not null)
                CryptographicOperations.ZeroMemory(credentialBytes);
            if (connection is not null)
                await connection.DisposeAsync().ConfigureAwait(false);
        }
    }

    public async Task<object> CloseAsync(string requestId, JsonElement envelope)
    {
        try
        {
            var generation = envelope.GetProperty("generation");
            var sessionId = RequiredString(envelope.GetProperty("payload"), "sessionId", 128);
            return await SqlServerHostSessionRegistry.RemoveAsync(sessionId, generation)
                .ConfigureAwait(false)
                ? Success(requestId, new Dictionary<string, object?>())
                : Failure(requestId, "session_unknown", false);
        }
        catch (Exception)
        {
            return Failure(requestId, "session_unknown", false);
        }
    }

    internal static object Success(string requestId, object payload) => new
    {
        protocolVersion = 1,
        requestId,
        ok = true,
        payload,
    };

    internal static object Failure(string requestId, string code, bool retryable) => new
    {
        protocolVersion = 1,
        requestId,
        ok = false,
        error = new { code, retryable },
    };


    private static async Task<object> ReadIdentityAsync(
        SqlConnection connection,
        CancellationToken cancellationToken)
    {
        // Fixed, read-only identity query; no user-controlled SQL is accepted.
        await using var command = new SqlCommand("SELECT SUSER_SNAME()", connection)
        {
            CommandTimeout = 5,
        };
        var identity = await command.ExecuteScalarAsync(cancellationToken)
            .ConfigureAwait(false);
        return new Dictionary<string, object?>
        {
            ["kind"] = "sql_server_login",
            ["principal"] = identity is string value && value.Length <= 256
                ? value
                : null,
        };
    }

    private static string RequiredString(JsonElement payload, string key, int maximum)
    {
        if (!payload.TryGetProperty(key, out var item)
            || item.ValueKind != JsonValueKind.String)
            throw new InvalidDataException("Invalid provider request.");
        var value = item.GetString();
        if (string.IsNullOrWhiteSpace(value) || value.Length > maximum)
            throw new InvalidDataException("Invalid provider request.");
        return value;
    }

    private static string? OptionalString(JsonElement payload, string key, int maximum)
    {
        if (!payload.TryGetProperty(key, out var item) || item.ValueKind == JsonValueKind.Null)
            return null;
        if (item.ValueKind != JsonValueKind.String)
            throw new InvalidDataException("Invalid provider request.");
        var value = item.GetString();
        if (value is null || value.Length == 0 || value.Length > maximum)
            throw new InvalidDataException("Invalid provider request.");
        return value;
    }

    private static int RequiredInt(JsonElement payload, string key, int minimum, int maximum)
    {
        if (!payload.TryGetProperty(key, out var item)
            || !item.TryGetInt32(out var value)
            || value < minimum || value > maximum)
            throw new InvalidDataException("Invalid provider request.");
        return value;
    }

    private static bool RequiredBool(JsonElement payload, string key) =>
        payload.TryGetProperty(key, out var item)
        && item.ValueKind == JsonValueKind.True;
}
