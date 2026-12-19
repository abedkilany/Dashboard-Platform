using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

internal static class SqlServerCatalogReader
{
    private const int MaximumObjects = 10_000;
    private const int MaximumColumns = 100_000;
    private const int MaximumMetadataBytes = 4 * 1024 * 1024;
    private const int MaximumSnapshotBytes = 8 * 1024 * 1024;

    internal static async Task<SqlServerCatalog> ReadAsync(
        SqlConnection connection,
        string database,
        string quotedDatabase,
        CancellationToken cancellationToken)
    {
        var builders = new Dictionary<int, CatalogObjectBuilder>();
        var metadataBytes = 0;
        await using var command = connection.CreateCommand();
        command.CommandText = $"""
            SELECT TOP (@maximum)
                o.object_id, s.name, o.name, o.type,
                c.name, t.name, c.is_nullable, c.precision, c.scale, c.column_id
            FROM {quotedDatabase}.sys.objects AS o
            JOIN {quotedDatabase}.sys.schemas AS s ON s.schema_id = o.schema_id
            LEFT JOIN {quotedDatabase}.sys.columns AS c ON c.object_id = o.object_id
            LEFT JOIN {quotedDatabase}.sys.types AS t ON t.user_type_id = c.user_type_id
            WHERE o.type IN ('U', 'V') AND o.is_ms_shipped = 0
            ORDER BY s.name, o.name, o.object_id, c.column_id;
            """;
        command.Parameters.AddWithValue("@maximum", MaximumColumns + 1);
        var rows = 0;
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken)
            .ConfigureAwait(false))
        {
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                if (++rows > MaximumColumns)
                    throw new InvalidDataException("Catalog column cap exceeded.");
                var objectId = reader.GetInt32(0);
                if (!builders.TryGetValue(objectId, out var item))
                {
                    if (builders.Count >= MaximumObjects)
                        throw new InvalidDataException("Catalog object cap exceeded.");
                    AddMetadataBytes(ref metadataBytes, reader.GetString(1), reader.GetString(2));
                    item = new CatalogObjectBuilder(
                        reader.GetString(1),
                        reader.GetString(2),
                        reader.GetString(3).Trim() == "V" ? "view" : "table");
                    builders.Add(objectId, item);
                }
                if (!reader.IsDBNull(4))
                {
                    AddMetadataBytes(
                        ref metadataBytes,
                        reader.GetString(4),
                        reader.GetString(5));
                    item.Columns.Add(new SqlServerCatalogColumn(
                        reader.GetString(4),
                        reader.GetString(5),
                        reader.GetBoolean(6),
                        reader.GetByte(7),
                        reader.GetByte(8),
                        reader.GetInt32(9)));
                }
            }
        }

        var objects = builders.Values.OrderBy(item => item.Schema, StringComparer.Ordinal)
            .ThenBy(item => item.Name, StringComparer.Ordinal)
            .Select(item => new SqlServerCatalogObject(
                item.Schema,
                item.Name,
                item.Kind,
                item.Columns.OrderBy(column => column.Ordinal).ToArray()))
            .ToArray();
        var canonical = objects.Select(item => new
        {
            catalog = database,
            schema = item.Schema,
            name = item.Name,
            kind = item.Kind,
            columns = item.Columns.Select(column => new
            {
                name = column.Name,
                providerType = column.TypeName,
                logicalType = LogicalType(column.TypeName),
                nullable = column.Nullable,
                precision = column.Precision,
                scale = column.Scale,
                ordinal = column.Ordinal,
            }).ToArray(),
        }).ToArray();
        var bytes = JsonSerializer.SerializeToUtf8Bytes(canonical);
        if (bytes.Length > MaximumSnapshotBytes)
            throw new InvalidDataException("Catalog snapshot byte cap exceeded.");
        var hash = SHA256.HashData(bytes);
        var revision = BinaryPrimitives.ReadInt32BigEndian(hash) & int.MaxValue;
        if (revision == 0) revision = 1;
        return new SqlServerCatalog(objects, revision, "sha256:" + Convert.ToHexString(hash)
            .ToLowerInvariant());
    }

    private static void AddMetadataBytes(ref int total, params string[] values)
    {
        foreach (var value in values)
        {
            // Four bytes per UTF-16 code unit is a conservative UTF-8 upper bound.
            var bytes = checked(value.Length * 4);
            if (bytes > MaximumMetadataBytes - total)
                throw new InvalidDataException("Catalog metadata byte cap exceeded.");
            total += bytes;
        }
    }

    internal static string LogicalType(string name) => name.ToLowerInvariant() switch
    {
        "bit" => "boolean",
        "tinyint" or "smallint" or "int" or "bigint" => "integer",
        "decimal" or "numeric" or "money" or "smallmoney" => "decimal",
        "real" or "float" => "number",
        "char" or "nchar" or "varchar" or "nvarchar" or "text" or "ntext"
            or "uniqueidentifier" or "xml" => "text",
        "date" => "date",
        "time" => "time",
        "datetime" or "datetime2" or "smalldatetime" or "datetimeoffset" => "datetime",
        "binary" or "varbinary" or "image" or "rowversion" or "timestamp" => "binary",
        _ => "unsupported:" + name.ToLowerInvariant(),
    };

    private sealed class CatalogObjectBuilder(string schema, string name, string kind)
    {
        internal string Schema { get; } = schema;
        internal string Name { get; } = name;
        internal string Kind { get; } = kind;
        internal List<SqlServerCatalogColumn> Columns { get; } = [];
    }
}

internal sealed record SqlServerCatalog(
    IReadOnlyList<SqlServerCatalogObject> Objects,
    int Revision,
    string Fingerprint);

internal sealed record SqlServerCatalogObject(
    string Schema,
    string Name,
    string Kind,
    IReadOnlyList<SqlServerCatalogColumn> Columns);

internal sealed record SqlServerCatalogColumn(
    string Name,
    string TypeName,
    bool Nullable,
    int Precision,
    int Scale,
    int Ordinal);
