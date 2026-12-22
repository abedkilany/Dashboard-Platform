using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Encodes bounded SQL Server values using the R1 tagged scalar grammar.</summary>
internal static class SqlServerExecuteResultCodec
{
    private const int MaximumTextChars = 64 * 1024;

    internal static async Task<object?> ReadTypedValueAsync(
        SqlDataReader reader,
        int ordinal,
        string logicalType,
        CancellationToken cancellationToken)
    {
        if (await reader.IsDBNullAsync(ordinal, cancellationToken).ConfigureAwait(false))
            return new Dictionary<string, object?> { ["kind"] = "null" };
        object value = logicalType switch
        {
            "boolean" => new Dictionary<string, object?>
                { ["kind"] = "boolean", ["value"] = reader.GetBoolean(ordinal) },
            "integer" => new Dictionary<string, object?>
                { ["kind"] = "integer", ["value"] = Convert.ToString(reader.GetValue(ordinal), CultureInfo.InvariantCulture)! },
            "decimal" => new Dictionary<string, object?>
                { ["kind"] = "decimal", ["value"] = ReadDecimal(reader, ordinal) },
            "date" => new Dictionary<string, object?>
                { ["kind"] = "date", ["value"] = reader.GetDateTime(ordinal).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) },
            "time" => new Dictionary<string, object?>
                { ["kind"] = "time", ["value"] = ReadTime(reader, ordinal) },
            "datetime" => new Dictionary<string, object?>
                { ["kind"] = "datetime", ["value"] = ReadUtcDateTime(reader, ordinal) },
            "text" => new Dictionary<string, object?>
                { ["kind"] = "text", ["value"] = await ReadBoundedTextAsync(reader, ordinal, cancellationToken).ConfigureAwait(false) },
            "binary" => new Dictionary<string, object?>
                { ["kind"] = "binary", ["value"] = Convert.ToBase64String(ReadBoundedBinary(reader, ordinal)) },
            _ => throw new NotSupportedException("SQL Server result type is not in the typed wire subset."),
        };
        return value;
    }

    private static string ReadDecimal(SqlDataReader reader, int ordinal) =>
        reader.GetDataTypeName(ordinal).ToLowerInvariant() is "money" or "smallmoney"
            ? reader.GetSqlMoney(ordinal).Value.ToString(CultureInfo.InvariantCulture)
            : reader.GetSqlDecimal(ordinal).ToString();

    private static string ReadUtcDateTime(SqlDataReader reader, int ordinal)
    {
        var value = reader.GetValue(ordinal);
        DateTime utc = value switch
        {
            DateTimeOffset offset => offset.UtcDateTime,
            DateTime dateTime when dateTime.Kind == DateTimeKind.Utc => dateTime,
            DateTime dateTime => DateTime.SpecifyKind(dateTime, DateTimeKind.Utc),
            _ => throw new InvalidDataException(),
        };
        if (utc.Ticks % 10 != 0) throw new InvalidDataException();
        return utc.ToString("yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'", CultureInfo.InvariantCulture);
    }

    private static string ReadTime(SqlDataReader reader, int ordinal)
    {
        var value = reader.GetTimeSpan(ordinal);
        if (value < TimeSpan.Zero || value >= TimeSpan.FromDays(1))
            throw new InvalidDataException();
        return value.ToString(@"hh\:mm\:ss\.fffffff", CultureInfo.InvariantCulture)
            .TrimEnd('0').TrimEnd('.');
    }

    private static async Task<string> ReadBoundedTextAsync(
        SqlDataReader reader,
        int ordinal,
        CancellationToken cancellationToken)
    {
        if (reader.GetDataTypeName(ordinal).Equals("uniqueidentifier", StringComparison.OrdinalIgnoreCase))
            return reader.GetGuid(ordinal).ToString("D", CultureInfo.InvariantCulture);
        if (reader.GetDataTypeName(ordinal).Equals("xml", StringComparison.OrdinalIgnoreCase))
            throw new NotSupportedException("SQL Server XML values are not enabled for bounded streaming.");
        var length = reader.GetChars(ordinal, 0, null, 0, 0);
        if (length is < 0 or > MaximumTextChars) throw new InvalidDataException();
        var buffer = new char[(int)length];
        var read = reader.GetChars(ordinal, 0, buffer, 0, buffer.Length);
        if (read != buffer.Length) throw new InvalidDataException();
        cancellationToken.ThrowIfCancellationRequested();
        return new string(buffer);
    }

    private static byte[] ReadBoundedBinary(SqlDataReader reader, int ordinal)
    {
        var length = reader.GetBytes(ordinal, 0, null, 0, 0);
        if (length is < 0 or > MaximumTextChars) throw new InvalidDataException();
        var buffer = new byte[(int)length];
        var read = reader.GetBytes(ordinal, 0, buffer, 0, buffer.Length);
        if (read != buffer.Length) throw new InvalidDataException();
        return buffer;
    }

    internal static int EstimateJsonBytes(object? value)
    {
        if (value is not Dictionary<string, object?> item) return 16;
        var raw = item.TryGetValue("value", out var field) ? field : null;
        return raw switch
        {
            null => 16,
            bool => 20,
            string text => checked(Encoding.UTF8.GetByteCount(text) + 32),
            _ => 32,
        };
    }


}
