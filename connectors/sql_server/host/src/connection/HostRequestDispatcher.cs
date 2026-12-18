using System.Collections.Concurrent;
using System.Text.Json;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Correlates bounded operations and scopes cancellation to one session.</summary>
internal sealed class HostRequestDispatcher
{
    private readonly HostRegistry _registry = new();
    private readonly SqlServerExecuteHostHandler _execute = new();
    private readonly ConcurrentDictionary<string, ActiveRequest> _active = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, byte> _seen = new(StringComparer.Ordinal);
    private readonly List<Task> _tasks = new();
    private readonly Stream _output;
    private readonly SemaphoreSlim _writerGate;
    private readonly CancellationToken _shutdown;

    internal HostRequestDispatcher(Stream output, SemaphoreSlim writerGate, CancellationToken shutdown)
    {
        _output = output;
        _writerGate = writerGate;
        _shutdown = shutdown;
    }

    internal async Task AcceptFrameAsync(byte[] frame)
    {
        _tasks.RemoveAll(task => task.IsCompleted);
        JsonDocument? document = null;
        try
        {
            document = HostFrameProtocol.ParseFrame(frame);
            var envelope = document.RootElement;
            var requestId = envelope.GetProperty("requestId").GetString()!;
            var operation = envelope.GetProperty("operation").GetString()!;
            if (_seen.Count >= HostFrameProtocol.MaxSeenRequests)
                throw new InvalidDataException();
            if (!_seen.TryAdd(requestId, 0))
            {
                await HostFrameProtocol.WriteFrameAsync(
                    _output, _writerGate,
                    HostRegistry.Failure(requestId, "duplicate_request", false),
                    _shutdown).ConfigureAwait(false);
                return;
            }
            if (operation == "cancel")
            {
                var response = Cancel(envelope, requestId);
                await HostFrameProtocol.WriteFrameAsync(_output, _writerGate, response, _shutdown)
                    .ConfigureAwait(false);
                return;
            }
            if (_active.Count >= HostFrameProtocol.MaxActiveRequests)
            {
                await HostFrameProtocol.WriteFrameAsync(
                    _output, _writerGate,
                    HostRegistry.Failure(requestId, "host_busy", true),
                    _shutdown).ConfigureAwait(false);
                return;
            }

            var cancellation = CancellationTokenSource.CreateLinkedTokenSource(_shutdown);
            var payload = envelope.GetProperty("payload");
            var sessionId = payload.TryGetProperty("sessionId", out var sessionElement)
                && sessionElement.ValueKind == JsonValueKind.String
                    ? sessionElement.GetString()
                    : null;
            SqlServerHostGeneration? generation = envelope.TryGetProperty("generation", out var generationElement)
                ? SqlServerHostGeneration.Parse(generationElement)
                : null;
            var request = new ActiveRequest(requestId, sessionId, generation, cancellation);
            if (!_active.TryAdd(requestId, request))
            {
                cancellation.Dispose();
                await HostFrameProtocol.WriteFrameAsync(
                    _output, _writerGate,
                    HostRegistry.Failure(requestId, "duplicate_request", false),
                    _shutdown).ConfigureAwait(false);
                return;
            }

            var ownedDocument = document;
            document = null;
            _tasks.Add(ProcessRequestAsync(frame, ownedDocument, request, operation));
            frame = Array.Empty<byte>();
        }
        finally
        {
            document?.Dispose();
            if (frame.Length != 0)
                System.Security.Cryptography.CryptographicOperations.ZeroMemory(frame);
        }
    }

    internal async Task CompleteAsync() => await Task.WhenAll(_tasks).ConfigureAwait(false);

    internal void CancelActive()
    {
        foreach (var request in _active.Values) request.Cancellation.Cancel();
    }

    private async Task ProcessRequestAsync(
        byte[] frame,
        JsonDocument document,
        ActiveRequest request,
        string operation)
    {
        object response;
        try
        {
            response = operation == "execute"
                ? await _execute.ExecuteAsync(
                    request.RequestId,
                    document.RootElement,
                    request.Cancellation.Token).ConfigureAwait(false)
                : await _registry.DispatchAsync(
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
            _active.TryRemove(request.RequestId, out _);
            request.Cancellation.Dispose();
            document.Dispose();
            System.Security.Cryptography.CryptographicOperations.ZeroMemory(frame);
        }

        try
        {
            await HostFrameProtocol.WriteFrameAsync(
                _output, _writerGate, response, CancellationToken.None).ConfigureAwait(false);
        }
        catch (Exception)
        {
            // The parent pipe may close before the response; do not expose
            // provider details on stderr or another channel.
        }
    }

    private object Cancel(JsonElement envelope, string requestId)
    {
        try
        {
            var payload = envelope.GetProperty("payload");
            var sessionId = HostFrameProtocol.RequiredString(payload, "sessionId", 128);
            var targetId = HostFrameProtocol.RequiredString(payload, "targetRequestId", 128);
            var generation = SqlServerHostGeneration.Parse(envelope.GetProperty("generation"));
            if (!_active.TryGetValue(targetId, out var target)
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

    private sealed record ActiveRequest(
        string RequestId,
        string? SessionId,
        SqlServerHostGeneration? Generation,
        CancellationTokenSource Cancellation);
}
