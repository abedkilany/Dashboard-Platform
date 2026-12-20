using System.Data;
using System.Data.Common;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using MySqlConnector;
using Npgsql;
using Oracle.ManagedDataAccess.Client;

namespace DashboardPlatform.Connectors.RelationalHost;

internal static class SnapshotReader
{
    private static readonly Regex DecimalText = new(
        @"\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?\z",
        RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

    internal static async Task<object> ReadAsync(SnapshotRequest request, CancellationToken cancellation)
    {
        await using var connection = CreateConnection(request);
        await connection.OpenAsync(cancellation);
        await using var transaction = await BeginTransactionAsync(connection, cancellation);
        if (connection is not MySqlConnection)
        {
            await using var readOnly = CreateCommand(connection, transaction, request);
            readOnly.CommandText = "SET TRANSACTION READ ONLY";
            await readOnly.ExecuteNonQueryAsync(cancellation);
        }

        var columns = await ReadColumnsAsync(connection, transaction, request, cancellation);
        var primaryKey = await ReadPrimaryKeyAsync(connection, transaction, request, cancellation);
        var projection = request.Columns.Select(name =>
            columns.TryGetValue(name, out var column) ? column : throw new InvalidDataException()).ToArray();
        if (primaryKey.Count == 0) throw new InvalidDataException();

        var mysqlDialect = connection is MySqlConnection;
        var table = $"{Quote(request.Schema, mysqlDialect)}.{Quote(request.Table, mysqlDialect)}";
        var selected = string.Join(", ", projection.Select(column => ColumnExpression(column, connection)));
        var order = string.Join(", ", primaryKey.Select(name => Quote(name, mysqlDialect)));
        var count = request.Limit + 1;
        await using var command = CreateCommand(connection, transaction, request);
        var limit = connection is OracleConnection ? $"FETCH FIRST {count} ROWS ONLY" : $"LIMIT {count}";
        command.CommandText = $"SELECT {selected} FROM {table} ORDER BY {order} {limit}";
        var rows = new List<object?[]>(request.Limit);
        var bytes = projection.Sum(column => column.name.Length * 6 + 128);
        var partial = false;
        await using (var reader = await command.ExecuteReaderAsync(CommandBehavior.SequentialAccess, cancellation))
        {
            while (await reader.ReadAsync(cancellation))
            {
                if (rows.Count >= request.Limit)
                {
                    partial = true;
                    break;
                }
                var row = new object?[projection.Length];
                for (var index = 0; index < projection.Length; index++)
                {
                    var value = await reader.IsDBNullAsync(index, cancellation)
                        ? null : reader.GetValue(index);
                    var scalar = ToWire(projection[index].logicalType, value);
                    bytes = checked(bytes + scalar.Bytes);
                    if (bytes > request.MaxBytes) throw new InvalidDataException();
                    row[index] = scalar.Value;
                }
                rows.Add(row);
            }
        }
        await transaction.RollbackAsync(cancellation);
        return new { columns = projection, rows, partial };
    }

    private static async Task<DbTransaction> BeginTransactionAsync(
        DbConnection connection, CancellationToken cancellation)
    {
        return connection switch
        {
            MySqlConnection mysql => await mysql.BeginTransactionAsync(IsolationLevel.RepeatableRead, true, cancellation),
            NpgsqlConnection postgres => await postgres.BeginTransactionAsync(IsolationLevel.RepeatableRead, cancellation),
            _ => await connection.BeginTransactionAsync(cancellation),
        };
    }

    private static string ColumnExpression(Column column, DbConnection connection)
    {
        var name = Quote(column.name, connection is MySqlConnection);
        // Keep exact numeric precision by requesting the provider's canonical
        // decimal text, bypassing the CLR decimal precision limit.
        return (column.logicalType, connection) switch
        {
            ("decimal", NpgsqlConnection) => $"CAST({name} AS text)",
            ("decimal", MySqlConnection) => $"CAST({name} AS CHAR)",
            _ => name,
        };
    }

    private static DbConnection CreateConnection(SnapshotRequest request)
    {
        switch (request.Provider)
        {
            case "postgresql":
                return new NpgsqlConnection(new NpgsqlConnectionStringBuilder
                {
                    Host = request.Host,
                    Port = request.Port,
                    Database = request.Database,
                    Username = request.Username,
                    Password = request.Password,
                    SslMode = SslMode.VerifyFull,
                    Pooling = false,
                    Timeout = request.TimeoutSeconds,
                    CommandTimeout = request.TimeoutSeconds,
                }.ConnectionString);
            case "mysql":
            case "mariadb":
                return new MySqlConnection(new MySqlConnectionStringBuilder
                {
                    Server = request.Host,
                    Port = (uint)request.Port,
                    Database = request.Database,
                    UserID = request.Username,
                    Password = request.Password,
                    SslMode = MySqlSslMode.VerifyFull,
                    Pooling = false,
                    AllowLoadLocalInfile = false,
                    TreatTinyAsBoolean = false,
                    ConnectionTimeout = (uint)request.TimeoutSeconds,
                    DefaultCommandTimeout = (uint)request.TimeoutSeconds,
                }.ConnectionString);
            case "oracle":
                var descriptor = $"(DESCRIPTION=(ADDRESS=(PROTOCOL=TCPS)(HOST={request.Host})(PORT={request.Port}))"
                    + $"(CONNECT_DATA=(SERVICE_NAME={request.Database}))(SECURITY=(SSL_SERVER_DN_MATCH=YES)))";
                return new OracleConnection(new OracleConnectionStringBuilder
                {
                    DataSource = descriptor,
                    UserID = request.Username,
                    Password = request.Password,
                    Pooling = false,
                    ConnectionTimeout = request.TimeoutSeconds,
                }.ConnectionString);
            default:
                throw new InvalidDataException();
        }
    }

    private static async Task<Dictionary<string, Column>> ReadColumnsAsync(
        DbConnection connection, DbTransaction transaction, SnapshotRequest request, CancellationToken cancellation)
    {
        await using var command = CreateCommand(connection, transaction, request);
        var oracle = connection is OracleConnection;
        command.CommandText = oracle
            ? "SELECT c.COLUMN_NAME, c.DATA_TYPE, c.CHAR_LENGTH, c.NULLABLE FROM ALL_TAB_COLUMNS c "
                + "JOIN ALL_TABLES t ON t.OWNER=c.OWNER AND t.TABLE_NAME=c.TABLE_NAME "
                + "WHERE c.OWNER=:schemaName AND c.TABLE_NAME=:tableName ORDER BY c.COLUMN_ID "
                + "FETCH FIRST 257 ROWS ONLY"
            : "SELECT c.COLUMN_NAME, c.DATA_TYPE, c.CHARACTER_MAXIMUM_LENGTH, c.IS_NULLABLE "
                + "FROM INFORMATION_SCHEMA.COLUMNS c JOIN INFORMATION_SCHEMA.TABLES t "
                + "ON t.TABLE_SCHEMA=c.TABLE_SCHEMA AND t.TABLE_NAME=c.TABLE_NAME "
                + "WHERE c.TABLE_SCHEMA=@schemaName AND c.TABLE_NAME=@tableName "
                + "AND t.TABLE_TYPE='BASE TABLE' ORDER BY c.ORDINAL_POSITION LIMIT 257";
        AddTableParameters(command, request);
        await using var reader = await command.ExecuteReaderAsync(cancellation);
        var result = new Dictionary<string, Column>(StringComparer.Ordinal);
        var observed = 0;
        while (await reader.ReadAsync(cancellation))
        {
            if (++observed > 256) throw new InvalidDataException();
            var name = reader.GetString(0);
            var providerType = reader.GetString(1);
            var width = reader.IsDBNull(2) ? 0 : Convert.ToInt64(reader.GetValue(2), CultureInfo.InvariantCulture);
            var kind = LogicalType(providerType, width, connection);
            if (kind != null)
                result.Add(name, new Column(name, kind, reader.GetString(3) is "YES" or "Y"));
        }
        return result;
    }

    private static async Task<List<string>> ReadPrimaryKeyAsync(
        DbConnection connection, DbTransaction transaction, SnapshotRequest request, CancellationToken cancellation)
    {
        await using var command = CreateCommand(connection, transaction, request);
        command.CommandText = connection is OracleConnection
            ? "SELECT k.COLUMN_NAME FROM ALL_CONS_COLUMNS k JOIN ALL_CONSTRAINTS c "
                + "ON c.OWNER=k.OWNER AND c.CONSTRAINT_NAME=k.CONSTRAINT_NAME AND c.TABLE_NAME=k.TABLE_NAME "
                + "WHERE c.OWNER=:schemaName AND c.TABLE_NAME=:tableName AND c.CONSTRAINT_TYPE='P' "
                + "AND c.STATUS='ENABLED' ORDER BY k.POSITION FETCH FIRST 33 ROWS ONLY"
            : "SELECT k.COLUMN_NAME FROM INFORMATION_SCHEMA.KEY_COLUMN_USAGE k "
                + "JOIN INFORMATION_SCHEMA.TABLE_CONSTRAINTS c ON c.CONSTRAINT_SCHEMA=k.CONSTRAINT_SCHEMA "
                + "AND c.CONSTRAINT_NAME=k.CONSTRAINT_NAME AND c.TABLE_SCHEMA=k.TABLE_SCHEMA "
                + "AND c.TABLE_NAME=k.TABLE_NAME WHERE k.TABLE_SCHEMA=@schemaName AND k.TABLE_NAME=@tableName "
                + "AND c.CONSTRAINT_TYPE='PRIMARY KEY' ORDER BY k.ORDINAL_POSITION LIMIT 33";
        AddTableParameters(command, request);
        await using var reader = await command.ExecuteReaderAsync(cancellation);
        var result = new List<string>();
        while (await reader.ReadAsync(cancellation))
        {
            if (result.Count >= 32) throw new InvalidDataException();
            result.Add(reader.GetString(0));
        }
        return result;
    }

    private static DbCommand CreateCommand(DbConnection connection, DbTransaction transaction, SnapshotRequest request)
    {
        var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandTimeout = request.TimeoutSeconds;
        if (command is OracleCommand oracle) oracle.BindByName = true;
        return command;
    }

    private static void AddTableParameters(DbCommand command, SnapshotRequest request)
    {
        foreach (var (name, value) in new[] { ("schemaName", request.Schema), ("tableName", request.Table) })
        {
            var parameter = command.CreateParameter();
            parameter.ParameterName = name;
            parameter.DbType = DbType.String;
            parameter.Value = value;
            command.Parameters.Add(parameter);
        }
    }

    private static string Quote(string identifier, bool mysql)
    {
        if (identifier.Length is < 1 or > 128 || identifier.Any(char.IsControl))
            throw new InvalidDataException();
        var quote = mysql ? "`" : "\"";
        return quote + identifier.Replace(quote, quote + quote) + quote;
    }

    private static string? LogicalType(string providerType, long width, DbConnection connection)
    {
        var type = providerType.ToLowerInvariant();
        if (connection is NpgsqlConnection)
        {
            if (type == "timestamp with time zone") return "datetime";
            if (type == "time without time zone") return "time";
        }
        if (type.StartsWith("timestamp", StringComparison.Ordinal))
            return connection is OracleConnection ? null : "text";
        return type switch
        {
            "smallint" or "integer" or "int" or "bigint" or "tinyint" or "mediumint" => "integer",
            "decimal" or "numeric" or "number" => "decimal",
            "boolean" or "bool" => "boolean",
            "date" when connection is not OracleConnection => "date",
            "date" or "datetime" => "text",
            "varchar" or "varchar2" or "char" or "character" or "character varying" or "nvarchar2"
                when width is > 0 and <= 4096 => "text",
            _ => null,
        };
    }

    private static (object Value, int Bytes) ToWire(string target, object? value)
    {
        if (value == null) return (new { kind = "null" }, 32);
        return (target, value) switch
        {
            ("boolean", bool b) => (new { kind = "boolean", value = b }, 48),
            ("integer", sbyte or byte or short or ushort or int or uint or long) => Scalar("integer",
                Convert.ToInt64(value, CultureInfo.InvariantCulture).ToString(CultureInfo.InvariantCulture)),
            ("integer", ulong n) when n <= long.MaxValue => Scalar("integer", n.ToString(CultureInfo.InvariantCulture)),
            ("decimal", sbyte or byte or short or ushort or int or uint or long or ulong or decimal) =>
                DecimalScalar(Convert.ToDecimal(value, CultureInfo.InvariantCulture).ToString(CultureInfo.InvariantCulture)),
            ("decimal", string number) => DecimalScalar(number),
            ("date", DateOnly date) => Scalar("date", date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)),
            ("date", DateTime date) => Scalar("date", date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)),
            ("datetime", DateTime instant) when instant.Kind == DateTimeKind.Utc =>
                Scalar("datetime", instant.ToString("yyyy-MM-dd'T'HH:mm:ss.ffffff'Z'", CultureInfo.InvariantCulture)),
            ("time", TimeOnly time) => Scalar("time", time.ToString("HH:mm:ss.fffffff", CultureInfo.InvariantCulture)),
            ("text", DateTime date) => Scalar("text", date.ToString("O", CultureInfo.InvariantCulture)),
            ("text", DateTimeOffset instant) => Scalar("text", instant.ToString("O", CultureInfo.InvariantCulture)),
            ("text", DateOnly date) => Scalar("text", date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)),
            ("text", string text) when text.Length <= 4096 => Scalar("text", text),
            _ => throw new InvalidDataException(),
        };
    }

    private static (object Value, int Bytes) Scalar(string kind, string value) =>
        (new { kind, value }, checked(64 + value.Length * 6 + Encoding.UTF8.GetByteCount(value)));

    private static (object Value, int Bytes) DecimalScalar(string number)
    {
        if (number.Length > 512 || !DecimalText.IsMatch(number)) throw new InvalidDataException();
        var canonical = number.Contains('.') ? number.TrimEnd('0').TrimEnd('.') : number;
        return Scalar("decimal", canonical == "-0" ? "0" : canonical);
    }

    private sealed record Column(string name, string logicalType, bool nullable);
}
