using System.Collections.Concurrent;
using System.Text.Json;
using Microsoft.Data.SqlClient;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Generation copied from the authoritative Dart profile snapshot.</summary>
internal sealed record SqlServerHostGeneration(
    string ProjectId,
    string ProfileId,
    string IncarnationId,
    int ProfileRevision,
    string SourceId)
{
    internal static SqlServerHostGeneration Parse(JsonElement value)
    {
        var projectId = RequiredString(value, "projectId", 256);
        var profileId = RequiredString(value, "profileId", 256);
        var incarnationId = RequiredString(value, "incarnationId", 32);
        var sourceId = RequiredString(value, "sourceId", 512);
        if (!Guid.TryParseExact(incarnationId, "N", out _)
            || !IsLowerHex(incarnationId)
            || !value.TryGetProperty("profileRevision", out var revision)
            || !revision.TryGetInt32(out var profileRevision)
            || profileRevision < 1)
            throw new InvalidDataException("Invalid profile generation.");

        return new SqlServerHostGeneration(
            projectId, profileId, incarnationId, profileRevision, sourceId);
    }

    internal bool Matches(JsonElement value)
    {
        try { return this == Parse(value); }
        catch (InvalidDataException) { return false; }
    }

    private static string RequiredString(JsonElement value, string key, int maxLength)
    {
        if (!value.TryGetProperty(key, out var item)
            || item.ValueKind != JsonValueKind.String)
            throw new InvalidDataException("Invalid profile generation.");
        var text = item.GetString();
        if (string.IsNullOrWhiteSpace(text) || text.Length > maxLength)
            throw new InvalidDataException("Invalid profile generation.");
        return text;
    }

    private static bool IsLowerHex(string value) =>
        value.Length == 32 && value.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');
}

/// <summary>
/// Shared in-process host session map for connection, catalog and permission
/// handlers. Every access must present the generation captured at connect.
/// </summary>
internal static class SqlServerHostSessionRegistry
{
    private static readonly ConcurrentDictionary<string, SqlServerHostSession> Sessions = new();

    internal static void Add(string sessionId, SqlConnection connection, SqlServerHostGeneration generation)
    {
        if (string.IsNullOrWhiteSpace(sessionId) || sessionId.Length > 128
            || !Sessions.TryAdd(sessionId, new SqlServerHostSession(connection, generation)))
            throw new InvalidDataException("Provider session could not be registered.");
    }

    internal static bool TryGet(
        string sessionId,
        JsonElement suppliedGeneration,
        out SqlServerHostSession session)
    {
        if (Sessions.TryGetValue(sessionId, out session!)
            && session.Generation.Matches(suppliedGeneration))
            return true;
        session = null!;
        return false;
    }

    internal static async ValueTask<bool> RemoveAsync(
        string sessionId,
        JsonElement suppliedGeneration,
        CancellationToken cancellationToken = default)
    {
        if (!Sessions.TryGetValue(sessionId, out var session)
            || !session.Generation.Matches(suppliedGeneration))
            return false;
        await session.OperationGate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            // Recheck after waiting: an earlier request may have closed this
            // session while this close request was queued.
            if (!Sessions.TryGetValue(sessionId, out var current)
                || !ReferenceEquals(session, current)
                || !session.Generation.Matches(suppliedGeneration)
                || !Sessions.TryRemove(sessionId, out _))
                return false;
            SqlServerQueryCursorRegistry.RevokeSession(sessionId);
            await session.Connection.DisposeAsync().ConfigureAwait(false);
            return true;
        }
        finally
        {
            session.OperationGate.Release();
        }
    }
}

internal sealed record SqlServerHostSession(
    SqlConnection Connection,
    SqlServerHostGeneration Generation)
{
    /// <summary>Serializes all provider I/O and disposal for one SQL session.</summary>
    internal SemaphoreSlim OperationGate { get; } = new(1, 1);
}
