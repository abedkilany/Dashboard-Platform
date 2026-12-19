using System.Text;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Globalization;
using System.IO;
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
        EphemeralCertificateFile? certificateFile = null;
        string? expectedPrincipal = null;
        var certificatePinUsed = false;
        DateTimeOffset? certificatePinExpiresAt = null;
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

            if (authMode == "sqlPassword")
                expectedPrincipal = RequiredString(payload, "username", 256);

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
                var encoded = RequiredString(payload, "credentialBytesBase64", 24 * 1024);
                credentialBytes = Convert.FromBase64String(encoded);
                if (!string.Equals(Convert.ToBase64String(credentialBytes), encoded, StringComparison.Ordinal))
                    return Failure(requestId, "credentials_invalid", false);
                if (credentialBytes.Length is 0 or > 16 * 1024)
                    return Failure(requestId, "credentials_invalid", false);
                var password = new UTF8Encoding(false, true).GetString(credentialBytes);
                builder.UserID = expectedPrincipal;
                builder.Password = password;
                password = string.Empty;
                encoded = string.Empty;
            }
            else if (authMode == "windowsIntegrated")
            {
                if (!OperatingSystem.IsWindows()
                    || payload.GetProperty("username").ValueKind != JsonValueKind.Null
                    || payload.GetProperty("credentialBytesBase64").ValueKind != JsonValueKind.Null)
                    return Failure(requestId, "auth_mode_unsupported", false);
                builder.IntegratedSecurity = true;
            }
            else
            {
                return Failure(requestId, "auth_mode_unsupported", false);
            }

            // TrustServerCertificate is never a pin substitute. The only
            // exception is SqlClient's exact ServerCertificate match against
            // a one-attempt certificate file provided by the trusted consent
            // port and independently checked here.
            if (payload.TryGetProperty("trustServerCertificate", out var trust)
                && trust.ValueKind == JsonValueKind.True)
                return Failure(requestId, "tls_consent_unavailable", false);

            if (payload.TryGetProperty("certificatePin", out var pin)
                && pin.ValueKind != JsonValueKind.Null)
            {
                if (authMode != "sqlPassword" || expectedPrincipal is null)
                    return Failure(requestId, "tls_consent_unavailable", false);
                certificatePinExpiresAt = EphemeralCertificateFile.ReadExpiry(pin);
                certificateFile = EphemeralCertificateFile.Create(pin);
                builder.ServerCertificate = certificateFile.Path;
                certificatePinUsed = true;
            }

            connection = new SqlConnection(builder.ConnectionString);
            await connection.OpenAsync(cancellationToken).ConfigureAwait(false);
            if (certificatePinUsed
                && (certificatePinExpiresAt is null || certificatePinExpiresAt.Value <= DateTimeOffset.UtcNow))
                return Failure(requestId, "tls_consent_expired", false);
            // SqlClient reads ServerCertificate during TLS negotiation only;
            // remove the bounded public certificate file before other work.
            if (certificateFile is not null && !certificateFile.TryDelete())
            {
                return Failure(requestId, "tls_consent_cleanup_failed", false);
            }
            certificateFile = null;
            var identity = await ReadIdentityAsync(connection, cancellationToken)
                .ConfigureAwait(false);
            if (identity is not Dictionary<string, object?> identityEvidence
                || !identityEvidence.TryGetValue("principal", out var principalEvidence)
                || principalEvidence is not string authenticatedPrincipal
                || string.IsNullOrWhiteSpace(authenticatedPrincipal))
                return Failure(requestId, "identity_unknown", false);
            if (certificatePinUsed)
            {
                if (!string.Equals(authenticatedPrincipal, expectedPrincipal, StringComparison.OrdinalIgnoreCase))
                    return Failure(requestId, "tls_consent_scope_mismatch", false);
            }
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
        catch (InvalidTlsCertificatePinException)
        {
            return Failure(requestId, "tls_consent_invalid", false);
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
            certificateFile?.TryDelete();
            if (connection is not null)
                await connection.DisposeAsync().ConfigureAwait(false);
        }
    }

    public async Task<object> CloseAsync(
        string requestId,
        JsonElement envelope,
        CancellationToken cancellationToken = default)
    {
        try
        {
            var generation = envelope.GetProperty("generation");
            var sessionId = RequiredString(envelope.GetProperty("payload"), "sessionId", 128);
            return await SqlServerHostSessionRegistry.RemoveAsync(sessionId, generation, cancellationToken)
                .ConfigureAwait(false)
                ? Success(requestId, new Dictionary<string, object?>())
                : Failure(requestId, "session_unknown", false);
        }
        catch (OperationCanceledException)
        {
            return Failure(requestId, "operation_cancelled", true);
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

    private sealed class EphemeralCertificateFile
    {
        private EphemeralCertificateFile(string path) => Path = path;

        internal string Path { get; }

        internal static DateTimeOffset ReadExpiry(JsonElement pin)
        {
            try
            {
                var text = RequiredString(pin, "expiresAt", 64);
                if (!DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture,
                    DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var expiry)
                    || expiry <= DateTimeOffset.UtcNow
                    || expiry > DateTimeOffset.UtcNow.AddMinutes(5))
                    throw new InvalidTlsCertificatePinException();
                return expiry;
            }
            catch (InvalidTlsCertificatePinException) { throw; }
            catch (Exception) { throw new InvalidTlsCertificatePinException(); }
        }

        internal static EphemeralCertificateFile Create(JsonElement pin)
        {
            string? createdPath = null;
            byte[]? certificateDer = null;
            try
            {
                if (pin.ValueKind != JsonValueKind.Object)
                    throw new InvalidTlsCertificatePinException();
                var names = pin.EnumerateObject().Select(property => property.Name).ToArray();
                var expectedNames = new[] { "consentId", "sha256", "certificateDerBase64", "expiresAt" };
                if (names.Length != expectedNames.Length
                    || names.Distinct(StringComparer.Ordinal).Count() != expectedNames.Length
                    || expectedNames.Any(name => !names.Contains(name, StringComparer.Ordinal)))
                    throw new InvalidTlsCertificatePinException();
                var consentId = RequiredString(pin, "consentId", 256);
                var sha256 = RequiredString(pin, "sha256", 64);
                var encodedCertificate = RequiredString(pin, "certificateDerBase64", 24 * 1024);
                var expiresText = RequiredString(pin, "expiresAt", 64);
                if (consentId.Length == 0
                    || !System.Text.RegularExpressions.Regex.IsMatch(sha256, "^[0-9a-f]{64}$")
                    || !DateTimeOffset.TryParse(
                        expiresText,
                        CultureInfo.InvariantCulture,
                        DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal,
                        out var expiresAt)
                    || expiresAt <= DateTimeOffset.UtcNow
                    || expiresAt > DateTimeOffset.UtcNow.AddMinutes(5))
                    throw new InvalidTlsCertificatePinException();

                certificateDer = Convert.FromBase64String(encodedCertificate);
                if (certificateDer.Length is 0 or > 16 * 1024
                    || !string.Equals(Convert.ToBase64String(certificateDer), encodedCertificate, StringComparison.Ordinal))
                    throw new InvalidTlsCertificatePinException();

                using var certificate = X509CertificateLoader.LoadCertificate(certificateDer);
                var actualHash = Convert.ToHexString(
                    certificate.GetCertHash(HashAlgorithmName.SHA256)).ToLowerInvariant();
                var now = DateTimeOffset.UtcNow;
                if (!CryptographicOperations.FixedTimeEquals(
                        Encoding.ASCII.GetBytes(actualHash),
                        Encoding.ASCII.GetBytes(sha256))
                    || now < certificate.NotBefore.ToUniversalTime()
                    || now > certificate.NotAfter.ToUniversalTime())
                    throw new InvalidTlsCertificatePinException();

                // The path is generated inside the current user's private temp
                // directory; callers never supply a path. SqlClient reads the
                // file only during OpenAsync, after which Dispose deletes it.
                var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (string.IsNullOrWhiteSpace(localAppData))
                    throw new InvalidTlsCertificatePinException();
                var directory = System.IO.Path.Combine(localAppData, "DashboardPlatform", "cert-pin");
                Directory.CreateDirectory(directory);
                var path = System.IO.Path.Combine(
                    directory,
                    $"dashboard-sqlserver-pin-{Guid.NewGuid():N}.cer");
                createdPath = path;
                using var stream = new FileStream(
                    path,
                    FileMode.CreateNew,
                    FileAccess.Write,
                    FileShare.Read,
                    bufferSize: 4096,
                    FileOptions.WriteThrough);
                stream.Write(certificateDer);
                stream.Flush(flushToDisk: true);
                File.SetAttributes(path, FileAttributes.Hidden | FileAttributes.Temporary);
                createdPath = null;
                return new EphemeralCertificateFile(path);
            }
            catch (InvalidTlsCertificatePinException)
            {
                DeletePartialFile(createdPath);
                throw;
            }
            catch (Exception)
            {
                DeletePartialFile(createdPath);
                throw new InvalidTlsCertificatePinException();
            }
            finally
            {
                if (certificateDer is not null)
                    CryptographicOperations.ZeroMemory(certificateDer);
            }
        }

        private static void DeletePartialFile(string? path)
        {
            if (path is null) return;
            try
            {
                if (File.Exists(path)) File.Delete(path);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        internal bool TryDelete()
        {
            try
            {
                if (File.Exists(Path)) File.Delete(Path);
                return !File.Exists(Path);
            }
            catch (IOException)
            {
                return false;
            }
            catch (UnauthorizedAccessException)
            {
                return false;
            }
        }

        private static string RequiredString(JsonElement value, string key, int maximum)
        {
            if (!value.TryGetProperty(key, out var item)
                || item.ValueKind != JsonValueKind.String)
                throw new InvalidTlsCertificatePinException();
            var text = item.GetString();
            if (string.IsNullOrWhiteSpace(text) || text.Length > maximum)
                throw new InvalidTlsCertificatePinException();
            return text;
        }
    }

    private sealed class InvalidTlsCertificatePinException : Exception { }
}
