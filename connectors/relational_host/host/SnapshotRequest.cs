using System.Text.Json;
using System.Text.RegularExpressions;

namespace DashboardPlatform.Connectors.RelationalHost;

internal sealed class SnapshotRequest
{
    public required string Provider { get; init; }
    public required string Host { get; init; }
    public required int Port { get; init; }
    public required string Database { get; init; }
    public required string Schema { get; init; }
    public required string Table { get; init; }
    public required string[] Columns { get; init; }
    public required string Username { get; init; }
    public required string Password { get; init; }
    public required int Limit { get; init; }
    public required int MaxBytes { get; init; }
    public required int TimeoutSeconds { get; init; }

    private static readonly HashSet<string> Fields = new(StringComparer.Ordinal)
    {
        "provider", "host", "port", "database", "schema", "table", "columns",
        "username", "password", "limit", "maxBytes", "timeoutSeconds",
    };

    internal static SnapshotRequest Parse(JsonElement item)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        if (item.EnumerateObject().Any(property => !Fields.Contains(property.Name) || !seen.Add(property.Name))
            || seen.Count != Fields.Count) throw new InvalidDataException();

        var provider = Text(item.GetProperty("provider"), 16);
        var host = Text(item.GetProperty("host"), 253);
        var database = Text(item.GetProperty("database"), 128);
        var schema = Text(item.GetProperty("schema"), 128);
        if (provider is not ("postgresql" or "mysql" or "mariadb" or "oracle")
            || Uri.CheckHostName(host) is not (UriHostNameType.Dns or UriHostNameType.IPv4)
            || (provider == "oracle" && !Regex.IsMatch(database, @"^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$"))
            || (provider is "mysql" or "mariadb" && database != schema))
            throw new InvalidDataException();

        var raw = item.GetProperty("columns");
        if (raw.GetArrayLength() is < 1 or > 128) throw new InvalidDataException();
        var columns = raw.EnumerateArray().Select(value => Text(value, 128)).ToArray();
        if (columns.Distinct(StringComparer.Ordinal).Count() != columns.Length)
            throw new InvalidDataException();

        return new SnapshotRequest
        {
            Provider = provider,
            Host = host,
            Port = Number(item, "port", 1, 65535),
            Database = database,
            Schema = schema,
            Table = Text(item.GetProperty("table"), 128),
            Columns = columns,
            Username = Text(item.GetProperty("username"), 128),
            Password = Text(item.GetProperty("password"), 8192),
            Limit = Number(item, "limit", 1, 500),
            MaxBytes = Number(item, "maxBytes", 1, 768 * 1024),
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
