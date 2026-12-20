using System.Data;
using System.Data.Common;
using System.Security.Cryptography;
using System.Text.Json;
using MySqlConnector;
using Npgsql;
using Oracle.ManagedDataAccess.Client;

namespace DashboardPlatform.Connectors.RelationalHost;

internal static class CatalogReader
{
    private const int MaxObjects = 1000;

    internal static async Task<object> ReadAsync(CatalogRequest request, CancellationToken cancellation)
    {
        await using var connection = CreateConnection(request);
        await connection.OpenAsync(cancellation);
        await using var transaction = await BeginTransactionAsync(connection, cancellation);
        if (connection is not MySqlConnection)
        {
            await using var readOnly = connection.CreateCommand();
            readOnly.Transaction = transaction;
            readOnly.CommandText = "SET TRANSACTION READ ONLY";
            await readOnly.ExecuteNonQueryAsync(cancellation);
        }

        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandTimeout = request.TimeoutSeconds;
        if (command is OracleCommand oracle) oracle.BindByName = true;
        command.CommandText = connection is OracleConnection
            ? "SELECT TABLE_NAME FROM ALL_TABLES WHERE OWNER=:schemaName "
                + "ORDER BY TABLE_NAME FETCH FIRST 1001 ROWS ONLY"
            : "SELECT TABLE_NAME FROM INFORMATION_SCHEMA.TABLES "
                + "WHERE TABLE_SCHEMA=@schemaName AND TABLE_TYPE='BASE TABLE' "
                + "ORDER BY TABLE_NAME LIMIT 1001";
        var schema = command.CreateParameter();
        schema.ParameterName = "schemaName";
        schema.DbType = DbType.String;
        schema.Value = request.Schema;
        command.Parameters.Add(schema);

        var names = new List<string>();
        await using (var reader = await command.ExecuteReaderAsync(cancellation))
        {
            while (await reader.ReadAsync(cancellation))
            {
                if (names.Count == MaxObjects) throw new InvalidDataException();
                var name = reader.GetString(0);
                if (name.Length is < 1 or > 128 || name.Any(char.IsControl))
                    throw new InvalidDataException();
                names.Add(name);
            }
        }
        if (request.Offset > names.Count) throw new InvalidDataException();

        var fingerprintBytes = JsonSerializer.SerializeToUtf8Bytes(new
        {
            provider = request.Provider,
            database = request.Database,
            schema = request.Schema,
            names,
        });
        var fingerprint = Convert.ToHexString(SHA256.HashData(fingerprintBytes)).ToLowerInvariant();
        CryptographicOperations.ZeroMemory(fingerprintBytes);
        var page = names.Skip(request.Offset).Take(request.Limit).ToArray();
        var next = request.Offset + page.Length;
        var nextOffset = next < names.Count ? next : (int?)null;
        await transaction.RollbackAsync(cancellation);
        return new
        {
            schemaVersion = 1,
            fingerprint,
            total = names.Count,
            objects = page.Select(name => new { name, kind = "table" }).ToArray(),
            nextOffset,
        };
    }

    private static async Task<DbTransaction> BeginTransactionAsync(
        DbConnection connection,
        CancellationToken cancellation) => connection switch
        {
            MySqlConnection mysql => await mysql.BeginTransactionAsync(IsolationLevel.RepeatableRead, true, cancellation),
            NpgsqlConnection postgres => await postgres.BeginTransactionAsync(IsolationLevel.RepeatableRead, cancellation),
            _ => await connection.BeginTransactionAsync(cancellation),
        };

    private static DbConnection CreateConnection(CatalogRequest request) => request.Provider switch
    {
        "postgresql" => new NpgsqlConnection(new NpgsqlConnectionStringBuilder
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
        }.ConnectionString),
        "mysql" or "mariadb" => new MySqlConnection(new MySqlConnectionStringBuilder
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
        }.ConnectionString),
        "oracle" => new OracleConnection(new OracleConnectionStringBuilder
        {
            DataSource = $"(DESCRIPTION=(ADDRESS=(PROTOCOL=TCPS)(HOST={request.Host})(PORT={request.Port}))"
                + $"(CONNECT_DATA=(SERVICE_NAME={request.Database}))(SECURITY=(SSL_SERVER_DN_MATCH=YES)))",
            UserID = request.Username,
            Password = request.Password,
            Pooling = false,
            ConnectionTimeout = request.TimeoutSeconds,
        }.ConnectionString),
        _ => throw new InvalidDataException(),
    };
}
