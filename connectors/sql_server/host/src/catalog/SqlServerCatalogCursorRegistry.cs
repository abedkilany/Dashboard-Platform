using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>
/// Process-local continuation state. Cursor strings are random registry keys,
/// never offsets or caller-controlled provider positions.
/// </summary>
internal static class SqlServerCatalogCursorRegistry
{
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(2);
    private const int MaximumEntries = 10_000;
    private static readonly ConcurrentDictionary<string, Entry> Entries = new();
    private static readonly object Sync = new();

    internal static string Create(
        string sessionId,
        JsonElement generation,
        string operation,
        string resourceId,
        string fingerprint,
        int pageLimit,
        int offset)
    {
        if (string.IsNullOrWhiteSpace(sessionId)
            || string.IsNullOrWhiteSpace(operation)
            || string.IsNullOrWhiteSpace(resourceId)
            || string.IsNullOrWhiteSpace(fingerprint)
            || pageLimit < 1 || pageLimit > 500
            || offset < 1)
            throw new ArgumentException("Invalid catalog continuation state.");

        lock (Sync)
        {
            PruneExpired();
            if (Entries.Count >= MaximumEntries)
                throw new InvalidOperationException("Catalog continuation capacity exceeded.");

            var token = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
                .TrimEnd('=').Replace('+', '-').Replace('/', '_');
            var now = DateTimeOffset.UtcNow;
            var entry = new Entry(
                sessionId,
                GenerationKey(generation),
                operation,
                resourceId,
                fingerprint,
                pageLimit,
                offset,
                now.Add(Lifetime));
            if (!Entries.TryAdd(token, entry))
                throw new InvalidOperationException("Catalog continuation allocation failed.");
            return token;
        }
    }

    internal static bool TryResolve(
        string? token,
        string sessionId,
        JsonElement generation,
        string operation,
        string resourceId,
        string fingerprint,
        int pageLimit,
        out int offset)
    {
        offset = 0;
        if (string.IsNullOrEmpty(token) || token.Length > 2048
            || token.Any(character => !(char.IsAsciiLetterOrDigit(character)
                || character is '-' or '_')))
            return false;

        if (!Entries.TryGetValue(token, out var entry)) return false;
        if (DateTimeOffset.UtcNow >= entry.ExpiresAt)
        {
            Entries.TryRemove(token, out _);
            return false;
        }
        if (!string.Equals(entry.SessionId, sessionId, StringComparison.Ordinal)
            || !string.Equals(entry.Generation, GenerationKey(generation), StringComparison.Ordinal)
            || !string.Equals(entry.Operation, operation, StringComparison.Ordinal)
            || !string.Equals(entry.ResourceId, resourceId, StringComparison.Ordinal)
            || !string.Equals(entry.Fingerprint, fingerprint, StringComparison.Ordinal)
            || entry.PageLimit != pageLimit)
            return false;

        offset = entry.Offset;
        return true;
    }

    internal static string GenerationKey(JsonElement generation)
    {
        var project = RequiredString(generation, "projectId", 128);
        var profile = RequiredString(generation, "profileId", 128);
        var incarnation = RequiredString(generation, "incarnationId", 128);
        var revisionElement = generation.GetProperty("profileRevision");
        if (!revisionElement.TryGetInt32(out var revision) || revision < 1)
            throw new InvalidOperationException("Invalid catalog generation.");
        var source = RequiredString(generation, "sourceId", 128);
        return string.Join("\u001f", project, profile, incarnation, revision, source);
    }

    private static string RequiredString(JsonElement value, string name, int maximum)
    {
        if (!value.TryGetProperty(name, out var field)
            || field.ValueKind != JsonValueKind.String)
            throw new InvalidOperationException("Invalid catalog generation.");
        var result = field.GetString();
        if (string.IsNullOrWhiteSpace(result) || result.Length > maximum
            || result.Any(char.IsControl))
            throw new InvalidOperationException("Invalid catalog generation.");
        return result;
    }

    private static void PruneExpired()
    {
        var now = DateTimeOffset.UtcNow;
        foreach (var pair in Entries)
        {
            if (now >= pair.Value.ExpiresAt)
                Entries.TryRemove(pair.Key, out _);
        }
    }

    private sealed record Entry(
        string SessionId,
        string Generation,
        string Operation,
        string ResourceId,
        string Fingerprint,
        int PageLimit,
        int Offset,
        DateTimeOffset ExpiresAt);
}
