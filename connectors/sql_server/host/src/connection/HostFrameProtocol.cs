using System.Buffers.Binary;
using System.Text.Json;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Strict framing and schema validation for the private host wire.</summary>
internal static class HostFrameProtocol
{
    internal const int MaxFrameBytes = 1024 * 1024;
    internal const int MaxActiveRequests = 32;
    internal const int MaxSeenRequests = 100_000;

    internal static async Task<byte[]?> ReadFrameAsync(Stream input, CancellationToken cancellationToken)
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

    internal static JsonDocument ParseFrame(byte[] frame)
    {
        var document = JsonDocument.Parse(frame, new JsonDocumentOptions
        {
            AllowTrailingCommas = false,
            CommentHandling = JsonCommentHandling.Disallow,
            MaxDepth = 64,
        });
        try
        {
            var envelope = document.RootElement;
            HostPayloadValidator.ValidateRequest(envelope);
            return document;
        }
        catch
        {
            document.Dispose();
            throw;
        }
    }

    internal static async Task WriteFrameAsync(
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
}
