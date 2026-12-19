using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Short lived, one-use references to bounded query result tails.</summary>
internal static class SqlServerQueryCursorRegistry
{
    private const int MaximumCursors = 128;
    private const long MaximumBufferedBytes = 16 * 1024 * 1024;
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(2);
    private static readonly ConcurrentDictionary<string, Cursor> Cursors = new(StringComparer.Ordinal);
    private static long _bufferedBytes;

    internal static string? Issue(
        string session, SqlServerHostGeneration generation, string plan,
        string scope, IReadOnlyList<IReadOnlyList<object?>> rows, int offset)
    {
        Sweep();
        if (Cursors.Count >= MaximumCursors) return null;
        var size = JsonSerializer.SerializeToUtf8Bytes(rows).LongLength;
        if (size > 900 * 1024 || Interlocked.Read(ref _bufferedBytes) + size > MaximumBufferedBytes)
            return null;
        var token = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
        if (!Cursors.TryAdd(token, new Cursor(session, generation, plan, scope, rows, offset,
                DateTimeOffset.UtcNow + Lifetime, size))) return null;
        Interlocked.Add(ref _bufferedBytes, size);
        return token;
    }

    internal static bool TryConsume(
        string token, string session, SqlServerHostGeneration generation,
        string plan, string scope, out IReadOnlyList<IReadOnlyList<object?>> rows, out int offset)
    {
        rows = Array.Empty<IReadOnlyList<object?>>(); offset = 0;
        if (!Cursors.TryRemove(token, out var cursor)) return false;
        Interlocked.Add(ref _bufferedBytes, -cursor.Size);
        if (cursor.ExpiresAt <= DateTimeOffset.UtcNow || cursor.Session != session
            || cursor.Generation != generation || cursor.Plan != plan || cursor.Scope != scope)
            return false;
        rows = cursor.Rows; offset = cursor.Offset; return true;
    }

    internal static void RevokeSession(string session)
    {
        foreach (var entry in Cursors)
            if (entry.Value.Session == session && Cursors.TryRemove(entry.Key, out var removed))
                Interlocked.Add(ref _bufferedBytes, -removed.Size);
    }

    private static void Sweep()
    {
        foreach (var entry in Cursors)
            if (entry.Value.ExpiresAt <= DateTimeOffset.UtcNow && Cursors.TryRemove(entry.Key, out var removed))
                Interlocked.Add(ref _bufferedBytes, -removed.Size);
    }

    private sealed record Cursor(string Session, SqlServerHostGeneration Generation, string Plan,
        string Scope, IReadOnlyList<IReadOnlyList<object?>> Rows, int Offset, DateTimeOffset ExpiresAt,
        long Size);
}
