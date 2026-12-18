using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace DashboardPlatform.Connectors.SqlServer.Host;

internal static class Program
{
    private const int MaxFrameBytes = 1024 * 1024;
    private const int MaxActiveRequests = 32;
    private static readonly Regex RequestIdPattern = new("^[A-Za-z0-9_-]{1,128}$", RegexOptions.CultureInvariant);

    public static async Task<int> Main()
    {
        using var shutdown = new CancellationTokenSource();
        using var writerGate = new SemaphoreSlim(1, 1);
        var registry = new HostRegistry();
        var active = new ConcurrentDictionary<string, ActiveRequest>(StringComparer.Ordinal);
        var seen = new ConcurrentDictionary<string, byte>(StringComparer.Ordinal);
        var tasks = new List<Task>();
        var input = Console.OpenStandardInput();
        var output = Console.OpenStandardOutput();

        try
        {
            while (true)
            {
                var frame = await ReadFrameAsync(input, shutdown.Token).ConfigureAwait(false);
                if (frame is null) break;
                tasks.RemoveAll(task => task.IsCompleted);
                JsonDocument? document = null;
                try
                {
                    document = JsonDocument.Parse(frame, new JsonDocumentOptions
                    {
                        AllowTrailingCommas = false,
                        CommentHandling = JsonCommentHandling.Disallow,
                        MaxDepth = 64,
                    });
                    var envelope = document.RootElement;
                    ValidateUniqueProperties(envelope);
                    ValidateEnvelope(envelope);
                    var requestId = envelope.GetProperty("requestId").GetString()!;
                    var operation = envelope.GetProperty("operation").GetString()!;
                    ValidatePayload(operation, envelope.GetProperty("payload"));
                    if (seen.Count >= 100_000)
                        throw new InvalidDataException();
                    if (!seen.TryAdd(requestId, 0))
                    {
                        await WriteFrameAsync(output, writerGate,
                            HostRegistry.Failure(requestId, "duplicate_request", false), shutdown.Token)
                            .ConfigureAwait(false);
                        continue;
                    }
                    if (operation == "cancel")
                    {
                        var response = Cancel(envelope, requestId, active);
                        await WriteFrameAsync(output, writerGate, response, shutdown.Token).ConfigureAwait(false);
                        continue;
                    }
                    if (active.Count >= MaxActiveRequests)
                    {
                        await WriteFrameAsync(output, writerGate,
                            HostRegistry.Failure(requestId, "host_busy", true), shutdown.Token)
                            .ConfigureAwait(false);
                        continue;
                    }

                    var cancellation = CancellationTokenSource.CreateLinkedTokenSource(shutdown.Token);
                    var payload = envelope.GetProperty("payload");
                    var sessionId = payload.ValueKind == JsonValueKind.Object
                        && payload.TryGetProperty("sessionId", out var sessionElement)
                        && sessionElement.ValueKind == JsonValueKind.String
                            ? sessionElement.GetString()
                            : null;
                    SqlServerHostGeneration? generation = envelope.TryGetProperty("generation", out var generationElement)
                        ? SqlServerHostGeneration.Parse(generationElement)
                        : null;
                    var request = new ActiveRequest(requestId, sessionId, generation, cancellation);
                    if (!active.TryAdd(requestId, request))
                    {
                        cancellation.Dispose();
                        await WriteFrameAsync(output, writerGate,
                            HostRegistry.Failure(requestId, "duplicate_request", false), shutdown.Token)
                            .ConfigureAwait(false);
                        continue;
                    }
                    var ownedDocument = document;
                    document = null;
                    tasks.Add(ProcessRequestAsync(
                        ownedDocument,
                        frame,
                        request,
                        operation,
                        registry,
                        active,
                        output,
                        writerGate));
                    frame = Array.Empty<byte>();
                }
                catch (Exception)
                {
                    // Malformed or unknown protocol input terminates the host;
                    // no parser/provider detail is written to stdout or stderr.
                    shutdown.Cancel();
                    return 2;
                }
                finally
                {
                    document?.Dispose();
                    if (frame.Length != 0)
                        System.Security.Cryptography.CryptographicOperations.ZeroMemory(frame);
                }
            }

            await Task.WhenAll(tasks).ConfigureAwait(false);
            return 0;
        }
        catch (Exception)
        {
            shutdown.Cancel();
            foreach (var request in active.Values) request.Cancellation.Cancel();
            try { await Task.WhenAll(tasks).ConfigureAwait(false); }
            catch (Exception) { /* process is exiting; do not expose provider text */ }
            return 2;
        }
        finally
        {
            shutdown.Cancel();
            foreach (var request in active.Values) request.Cancellation.Cancel();
        }
    }

    private static async Task ProcessRequestAsync(
        JsonDocument document,
        byte[] frame,
        ActiveRequest request,
        string operation,
        HostRegistry registry,
        ConcurrentDictionary<string, ActiveRequest> active,
        Stream output,
        SemaphoreSlim writerGate)
    {
        object response;
        try
        {
            response = await registry.DispatchAsync(
                request.RequestId,
                operation,
                document.RootElement,
                request.Cancellation.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            response = HostRegistry.Failure(request.RequestId, "operation_cancelled", true);
        }
        catch (Exception)
        {
            response = HostRegistry.Failure(request.RequestId, "provider_unavailable", true);
        }
        finally
        {
            active.TryRemove(request.RequestId, out _);
            request.Cancellation.Dispose();
            document.Dispose();
            System.Security.Cryptography.CryptographicOperations.ZeroMemory(frame);
        }

        try
        {
            await WriteFrameAsync(output, writerGate, response, CancellationToken.None).ConfigureAwait(false);
        }
        catch (Exception)
        {
            // A closed parent pipe is a normal reason for this private process
            // to exit; never surface provider output on another channel.
        }
    }

    private static object Cancel(
        JsonElement envelope,
        string requestId,
        ConcurrentDictionary<string, ActiveRequest> active)
    {
        try
        {
            var payload = envelope.GetProperty("payload");
            RequireExactProperties(payload, "sessionId", "targetRequestId");
            var sessionId = RequiredString(payload, "sessionId", 128);
            var targetId = RequiredString(payload, "targetRequestId", 128);
            var generation = SqlServerHostGeneration.Parse(envelope.GetProperty("generation"));
            if (!active.TryGetValue(targetId, out var target)
                || target.SessionId != sessionId
                || target.Generation != generation)
                return HostRegistry.Failure(requestId, "request_unknown", false);
            target.Cancellation.Cancel();
            return SqlServerConnectionHostHandler.Success(requestId, new Dictionary<string, object?>());
        }
        catch (Exception)
        {
            return HostRegistry.Failure(requestId, "cancel_invalid", false);
        }
    }

    private static async Task<byte[]?> ReadFrameAsync(Stream input, CancellationToken cancellationToken)
    {
        var header = new byte[sizeof(uint)];
        var headerRead = await ReadExactlyAsync(input, header, allowEmpty: true, cancellationToken)
            .ConfigureAwait(false);
        if (!headerRead) return null;
        var size = BinaryPrimitives.ReadUInt32LittleEndian(header);
        if (size is 0 or > MaxFrameBytes) throw new InvalidDataException();
        var frame = new byte[(int)size];
        await ReadExactlyAsync(input, frame, allowEmpty: false, cancellationToken).ConfigureAwait(false);
        return frame;
    }

    private static async Task<bool> ReadExactlyAsync(
        Stream stream,
        Memory<byte> buffer,
        bool allowEmpty,
        CancellationToken cancellationToken)
    {
        var offset = 0;
        while (offset < buffer.Length)
        {
            var read = await stream.ReadAsync(buffer[offset..], cancellationToken).ConfigureAwait(false);
            if (read == 0)
            {
                if (offset == 0 && allowEmpty) return false;
                throw new EndOfStreamException();
            }
            offset += read;
        }
        return true;
    }

    private static async Task WriteFrameAsync(
        Stream output,
        SemaphoreSlim writerGate,
        object response,
        CancellationToken cancellationToken)
    {
        var payload = JsonSerializer.SerializeToUtf8Bytes(response);
        if (payload.Length is 0 or > MaxFrameBytes)
        {
            string fallbackRequestId;
            try
            {
                using var oversizedResponse = JsonDocument.Parse(payload);
                fallbackRequestId = oversizedResponse.RootElement
                    .GetProperty("requestId").GetString() ?? "response-error";
            }
            catch (Exception)
            {
                fallbackRequestId = "response-error";
            }
            System.Security.Cryptography.CryptographicOperations.ZeroMemory(payload);
            payload = JsonSerializer.SerializeToUtf8Bytes(
                HostRegistry.Failure(fallbackRequestId, "response_too_large", false));
        }
        var header = new byte[sizeof(uint)];
        BinaryPrimitives.WriteUInt32LittleEndian(header, (uint)payload.Length);
        await writerGate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            await output.WriteAsync(header, cancellationToken).ConfigureAwait(false);
            await output.WriteAsync(payload, cancellationToken).ConfigureAwait(false);
            await output.FlushAsync(cancellationToken).ConfigureAwait(false);
        }
        finally
        {
            writerGate.Release();
            System.Security.Cryptography.CryptographicOperations.ZeroMemory(payload);
        }
    }

    private static void ValidateEnvelope(JsonElement envelope)
    {
        if (envelope.ValueKind != JsonValueKind.Object
            || !envelope.TryGetProperty("protocolVersion", out var version)
            || version.ValueKind != JsonValueKind.Number || version.GetInt32() != 1
            || !envelope.TryGetProperty("requestId", out var requestId)
            || requestId.ValueKind != JsonValueKind.String
            || !RequestIdPattern.IsMatch(requestId.GetString() ?? string.Empty)
            || !envelope.TryGetProperty("operation", out var operation)
            || operation.ValueKind != JsonValueKind.String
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
                // Still enforce that unsupported operations do not smuggle in
                // arbitrary request content into an operation handler. The
                // registry returns a typed unsupported-operation response.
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
            || (cursor.ValueKind == JsonValueKind.String && cursor.GetString()!.Length > 2048))
            throw new InvalidDataException();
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

    private static void RequireExactProperties(JsonElement value, params string[] names)
    {
        if (value.ValueKind != JsonValueKind.Object) throw new InvalidDataException();
        var actual = value.EnumerateObject().Select(property => property.Name).ToArray();
        if (actual.Length != names.Length
            || actual.Distinct(StringComparer.Ordinal).Count() != names.Length
            || names.Any(name => !actual.Contains(name, StringComparer.Ordinal)))
            throw new InvalidDataException();
    }

    private static string RequiredString(JsonElement value, string name, int maximum)
    {
        if (!value.TryGetProperty(name, out var item)
            || item.ValueKind != JsonValueKind.String)
            throw new InvalidDataException();
        var text = item.GetString();
        if (string.IsNullOrWhiteSpace(text) || text.Length > maximum)
            throw new InvalidDataException();
        return text;
    }

    private sealed record ActiveRequest(
        string RequestId,
        string? SessionId,
        SqlServerHostGeneration? Generation,
        CancellationTokenSource Cancellation);
}
