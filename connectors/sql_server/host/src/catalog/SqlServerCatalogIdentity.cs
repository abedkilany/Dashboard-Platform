using System;
using System.IO;
using System.Text;

namespace DashboardPlatform.Connectors.SqlServer.Host;

internal static class SqlServerCatalogIdentity
{
    internal static string DatabaseId(string sourceId, string database) =>
        $"sqlserver:v1:database:{Part(sourceId)}:{Part(database)}";

    internal static string ParseDatabaseId(string value, string sourceId)
    {
        var prefix = $"sqlserver:v1:database:{Part(sourceId)}:";
        if (!value.StartsWith(prefix, StringComparison.Ordinal))
            throw new InvalidDataException("Invalid database identity.");
        var component = value[prefix.Length..];
        if (!IsBase64Url(component))
            throw new InvalidDataException("Invalid database identity.");
        var bytes = Convert.FromBase64String(component.Replace('-', '+').Replace('_', '/')
            .PadRight((component.Length + 3) / 4 * 4, '='));
        var database = Encoding.UTF8.GetString(bytes);
        if (string.IsNullOrWhiteSpace(database) || database.Length > 128 || database.Contains('\0'))
            throw new InvalidDataException("Invalid database identity.");
        return database;
    }

    internal static string ObjectId(string source, string database, string schema, string name) =>
        $"sqlserver:v1:object:{Part(source)}:{Part(database)}:{Part(schema)}:{Part(name)}";

    internal static string ColumnId(string table, string name) =>
        $"sqlserver:v1:column:{Part(table)}:{Part(name)}";

    internal static string QuoteIdentifier(string value)
    {
        if (string.IsNullOrWhiteSpace(value) || value.Contains('\0') || value.Length > 128)
            throw new InvalidDataException("Invalid SQL identifier.");
        return "[" + value.Replace("]", "]]", StringComparison.Ordinal) + "]";
    }

    private static string Part(string value) =>
        Convert.ToBase64String(Encoding.UTF8.GetBytes(value)).TrimEnd('=').Replace('+', '-').Replace('/', '_');

}
