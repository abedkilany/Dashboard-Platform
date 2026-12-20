using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text.Json;

namespace DashboardPlatform.Connectors.RelationalHost;

internal static class Program
{
    private const int MaxFrameBytes = 1024 * 1024;

    public static async Task<int> Main()
    {
        using var input = Console.OpenStandardInput();
        using var output = Console.OpenStandardOutput();
        try
        {
            await ServeAsync(input, output);
            return 0;
        }
        catch
        {
            return 2;
        }
    }

    private static async Task ServeAsync(Stream input, Stream output)
    {
        var hello = await ReadFrameAsync(input);
        try
        {
            using var document = JsonDocument.Parse(hello);
            var root = document.RootElement;
            var requestId = ReadRequestId(root, "hello");
            if (root.GetProperty("payload").EnumerateObject().Any())
                throw new InvalidDataException();
            await WriteAsync(output, requestId, new { protocolVersion = 1, host = "relational_snapshot" });
        }
        finally
        {
            CryptographicOperations.ZeroMemory(hello);
        }

        var frame = await ReadFrameAsync(input);
        try
        {
            using var document = JsonDocument.Parse(frame, new JsonDocumentOptions { MaxDepth = 16 });
            var root = document.RootElement;
            var operation = root.GetProperty("operation").GetString();
            if (operation is not ("execute" or "schema")) throw new InvalidDataException();
            var requestId = ReadRequestId(root, operation);
            try
            {
                var payload = root.GetProperty("payload");
                var timeoutSeconds = operation == "execute"
                    ? SnapshotRequest.Parse(payload).TimeoutSeconds
                    : CatalogRequest.Parse(payload).TimeoutSeconds;
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(timeoutSeconds));
                var result = operation == "execute"
                    ? await SnapshotReader.ReadAsync(SnapshotRequest.Parse(payload), timeout.Token)
                    : await CatalogReader.ReadAsync(CatalogRequest.Parse(payload), timeout.Token);
                await WriteAsync(output, requestId, result);
            }
            catch (OperationCanceledException)
            {
                await WriteAsync(output, requestId, null, "operation_cancelled");
            }
            catch
            {
                await WriteAsync(output, requestId, null, "relational_read_denied");
            }
        }
        finally
        {
            CryptographicOperations.ZeroMemory(frame);
        }

        // Keep the private pipe open until the caller tears down the process.
        // An exit notification must not race delivery of the final response.
        await input.ReadAtLeastAsync(new byte[1], 1, throwIfEndOfStream: false);
    }

    private static string ReadRequestId(JsonElement root, string operation)
    {
        var fields = new HashSet<string>(StringComparer.Ordinal)
        {
            "protocolVersion", "requestId", "operation", "payload",
        };
        if (root.EnumerateObject().Any(property => !fields.Remove(property.Name))
            || fields.Count != 0
            || root.GetProperty("protocolVersion").GetInt32() != 1
            || root.GetProperty("operation").GetString() != operation
            || root.GetProperty("payload").ValueKind != JsonValueKind.Object)
            throw new InvalidDataException();
        var id = root.GetProperty("requestId").GetString() ?? throw new InvalidDataException();
        if (id.Length is < 1 or > 128 || id.Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('-' or '_')))
            throw new InvalidDataException();
        return id;
    }

    private static async Task<byte[]> ReadFrameAsync(Stream input)
    {
        var header = new byte[4];
        await input.ReadExactlyAsync(header);
        var length = BinaryPrimitives.ReadInt32LittleEndian(header);
        if (length is < 1 or > MaxFrameBytes) throw new InvalidDataException();
        var frame = new byte[length];
        try
        {
            await input.ReadExactlyAsync(frame);
            return frame;
        }
        catch
        {
            CryptographicOperations.ZeroMemory(frame);
            throw;
        }
    }

    private static async Task WriteAsync(Stream output, string requestId, object? result, string? error = null)
    {
        object envelope = error is null
            ? new { protocolVersion = 1, requestId, ok = true, payload = result }
            : new { protocolVersion = 1, requestId, ok = false, error = new { code = error, retryable = false } };
        var body = JsonSerializer.SerializeToUtf8Bytes(envelope);
        try
        {
            if (body.Length > MaxFrameBytes) throw new InvalidDataException();
            var header = new byte[4];
            BinaryPrimitives.WriteInt32LittleEndian(header, body.Length);
            await output.WriteAsync(header);
            await output.WriteAsync(body);
            await output.FlushAsync();
        }
        finally
        {
            CryptographicOperations.ZeroMemory(body);
        }
    }
}
