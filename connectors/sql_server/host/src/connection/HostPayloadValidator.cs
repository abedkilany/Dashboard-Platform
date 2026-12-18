using System.Text.Json;
using System.Text.RegularExpressions;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Rejects ambiguous keys, unknown fields and malformed operation DTOs.</summary>
internal static class HostPayloadValidator
{
    private static readonly Regex RequestIdPattern = new("^[A-Za-z0-9_-]{1,128}$", RegexOptions.CultureInvariant);

    internal static void ValidateRequest(JsonElement envelope)
    {
        ValidateUniqueProperties(envelope);
        if (envelope.ValueKind != JsonValueKind.Object
            || !envelope.TryGetProperty("protocolVersion", out var version)
            || version.ValueKind != JsonValueKind.Number || version.GetInt32() != 1
            || !envelope.TryGetProperty("requestId", out var requestId)
            || requestId.ValueKind != JsonValueKind.String
            || !RequestIdPattern.IsMatch(requestId.GetString() ?? string.Empty)
            || !envelope.TryGetProperty("operation", out var operation)
            || operation.ValueKind != JsonValueKind.String
            || string.IsNullOrWhiteSpace(operation.GetString())
            || operation.GetString()!.Length > 64
            || operation.GetString()!.Any(char.IsControl)
            || !envelope.TryGetProperty("payload", out var payload)
            || payload.ValueKind != JsonValueKind.Object)
            throw new InvalidDataException();

        var operationName = operation.GetString();
        var hasGeneration = envelope.TryGetProperty("generation", out var generation);
        if (operationName == "hello")
        {
            RequireExactProperties(envelope, "protocolVersion", "requestId", "operation", "payload");
            RequireExactProperties(payload);
        }
        else if (!hasGeneration || generation.ValueKind != JsonValueKind.Object)
        {
            throw new InvalidDataException();
        }
        else
        {
            RequireExactProperties(envelope, "protocolVersion", "requestId", "operation", "generation", "payload");
            _ = SqlServerHostGeneration.Parse(generation);
        }
        ValidatePayload(operationName!, payload);
    }

    private static void ValidatePayload(string operation, JsonElement payload)
    {
        switch (operation)
        {
            case "hello":
                RequireExactProperties(payload);
                break;
            case "connect":
                RequireExactProperties(payload,
                    "host", "port", "database", "authMode", "username",
                    "credentialBytesBase64", "encrypt", "trustServerCertificate", "certificatePin");
                var authMode = RequiredString(payload, "authMode", 32);
                if (payload.GetProperty("database").ValueKind is not (JsonValueKind.Null or JsonValueKind.String)
                    || payload.GetProperty("username").ValueKind is not (JsonValueKind.Null or JsonValueKind.String)
                    || payload.GetProperty("credentialBytesBase64").ValueKind is not (JsonValueKind.Null or JsonValueKind.String)
                    || payload.GetProperty("certificatePin").ValueKind is not (JsonValueKind.Null or JsonValueKind.Object)
                    || payload.GetProperty("encrypt").ValueKind != JsonValueKind.True
                    || payload.GetProperty("trustServerCertificate").ValueKind != JsonValueKind.False
                    || !payload.GetProperty("port").TryGetInt32(out var port) || port is < 1 or > 65535
                    || RequiredString(payload, "host", 253).Any(char.IsControl)
                    || RequiredString(payload, "host", 253).IndexOfAny(new[] { ';', ',', '/', '\\', '@' }) >= 0
                    || (authMode == "sqlPassword"
                        && (payload.GetProperty("username").ValueKind != JsonValueKind.String
                            || payload.GetProperty("credentialBytesBase64").ValueKind != JsonValueKind.String))
                    || (authMode == "windowsIntegrated"
                        && (payload.GetProperty("username").ValueKind != JsonValueKind.Null
                            || payload.GetProperty("credentialBytesBase64").ValueKind != JsonValueKind.Null))
                    || authMode is not ("sqlPassword" or "windowsIntegrated"))
                    throw new InvalidDataException();
                foreach (var optionalTextName in new[] { "database", "username", "credentialBytesBase64" })
                {
                    var optionalText = payload.GetProperty(optionalTextName);
                    if (optionalText.ValueKind == JsonValueKind.String
                        && optionalText.GetString()!.Any(char.IsControl))
                        throw new InvalidDataException();
                }
                break;
            case "close":
                RequireExactProperties(payload, "sessionId");
                _ = RequiredString(payload, "sessionId", 128);
                break;
            case "cancel":
                RequireExactProperties(payload, "sessionId", "targetRequestId");
                _ = RequiredString(payload, "sessionId", 128);
                _ = RequiredString(payload, "targetRequestId", 128);
                break;
            case "listDatabases":
                RequireExactProperties(payload, "sessionId", "page");
                _ = RequiredString(payload, "sessionId", 128);
                ValidatePage(payload.GetProperty("page"), 500);
                break;
            case "schema":
                RequireExactProperties(payload, "sessionId", "databaseId", "page");
                _ = RequiredString(payload, "sessionId", 128);
                _ = RequiredString(payload, "databaseId", 4096);
                ValidatePage(payload.GetProperty("page"), 500);
                break;
            case "grants":
                RequireExactProperties(payload, "sessionId", "resource");
                _ = RequiredString(payload, "sessionId", 128);
                var resource = payload.GetProperty("resource");
                RequireExactProperties(resource, "kind", "id");
                var kind = RequiredString(resource, "kind", 16);
                if (kind is not ("source" or "database" or "table"))
                    throw new InvalidDataException();
                _ = RequiredString(resource, "id", 4096);
                break;
            case "execute":
                RequireExactProperties(payload,
                    "sessionId", "planVersion", "planId", "modelRevision", "schema", "ast",
                    "parameters", "projection", "order", "limit", "budget", "deadlineUtc",
                    "grantScopes", "page");
                _ = RequiredString(payload, "sessionId", 128);
                break;
            default:
                // The registry returns a typed unsupported-operation response.
                break;
        }
    }

    private static void ValidatePage(JsonElement page, int maximumLimit)
    {
        RequireExactProperties(page, "limit", "cursor");
        if (!page.TryGetProperty("limit", out var limit)
            || !limit.TryGetInt32(out var value)
            || value < 1 || value > maximumLimit
            || !page.TryGetProperty("cursor", out var cursor)
            || cursor.ValueKind is not (JsonValueKind.Null or JsonValueKind.String)
            || (cursor.ValueKind == JsonValueKind.String
                && (cursor.GetString()!.Length is 0 or > 2048 || cursor.GetString()!.Any(char.IsControl))))
            throw new InvalidDataException();
    }

    internal static void RequireExactProperties(JsonElement value, params string[] names)
    {
        if (value.ValueKind != JsonValueKind.Object) throw new InvalidDataException();
        var actual = value.EnumerateObject().Select(property => property.Name).ToArray();
        if (actual.Length != names.Length
            || actual.Distinct(StringComparer.Ordinal).Count() != names.Length
            || names.Any(name => !actual.Contains(name, StringComparer.Ordinal)))
            throw new InvalidDataException();
    }

    internal static string RequiredString(JsonElement value, string name, int maximum)
    {
        if (!value.TryGetProperty(name, out var item)
            || item.ValueKind != JsonValueKind.String)
            throw new InvalidDataException();
        var text = item.GetString();
        if (string.IsNullOrWhiteSpace(text) || text.Length > maximum || text.Any(char.IsControl))
            throw new InvalidDataException();
        return text;
    }

    private static void ValidateUniqueProperties(JsonElement value)
    {
        if (value.ValueKind == JsonValueKind.Object)
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (var property in value.EnumerateObject())
            {
                if (!names.Add(property.Name)) throw new InvalidDataException();
                ValidateUniqueProperties(property.Value);
            }
        }
        else if (value.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in value.EnumerateArray()) ValidateUniqueProperties(item);
        }
    }
}
