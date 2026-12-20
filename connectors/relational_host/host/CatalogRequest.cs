using System.Text.Json;
using System.Text.RegularExpressions;

namespace DashboardPlatform.Connectors.RelationalHost;

internal sealed class CatalogRequest
{
    internal required string Provider { get; init; }
    internal required string Host { get; init; }
    internal required int Port { get; init; }
    internal required string Database { get; init; }
    internal required string Schema { get; init; }
    internal required string Username { get; init; }
    internal required string Password { get; init; }
    internal required int Offset { get; init; }
    internal required int Limit { get; init; }
    internal required int TimeoutSeconds { get; init; }

    private static readonly HashSet<string> Fields = new(StringComparer.Ordinal)
    {
        "provider", "host", "port", "database", "schema", "username",
        "password", "offset", "limit", "timeoutSeconds",
    };

    internal static CatalogRequest Parse(JsonElement item)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        if (item.EnumerateObject().Any(property =>
                !Fields.Contains(property.Name) || !seen.Add(property.Name)) ||
            seen.Count != Fields.Count) throw new InvalidDataException();
        var provider = Text(item.GetProperty("provider"), 16);
        var host = Text(item.GetProperty("host"), 253);
        var database = Text(item.GetProperty("database"), 128);
        var schema = Text(item.GetProperty("schema"), 128);
        if (provider is not ("postgresql" or "mysql" or "mariadb" or "oracle") ||
            Uri.CheckHostName(host) is not (UriHostNameType.Dns or UriHostNameType.IPv4) ||
            (provider == "oracle" &&
             !Regex.IsMatch(database, @"^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$")) ||
            (provider is "mysql" or "mariadb" && database != schema))
            throw new InvalidDataException();

        return new CatalogRequest
        {
            Provider = provider,
            Host = host,
            Port = Number(item, "port", 1, 65535),
            Database = database,
            Schema = schema,
            Username = Text(item.GetProperty("username"), 128),
            Password = Text(item.GetProperty("password"), 8192),
            Offset = Number(item, "offset", 0, 1000),
            Limit = Number(item, "limit", 1, 100),
            TimeoutSeconds = Number(item, "timeoutSeconds", 1, 30),
        };
    }

    private static string Text(JsonElement item, int max)
    {
        var value = item.GetString() ?? throw new InvalidDataException();
        if (value.Length == 0 || value.Length > max || value.Any(char.IsControl))
            throw new InvalidDataException();
        return value;
    }

    private static int Number(JsonElement item, string name, int min, int max)
    {
        var value = item.GetProperty(name).GetInt32();
        if (value < min || value > max) throw new InvalidDataException();
        return value;
    }
}
