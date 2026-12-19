using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;

namespace DashboardPlatform.Connectors.SqlServer.Host;

/// <summary>Short lived, one-use references to bounded query result tails.</summary>
internal static class SqlServerQueryCursorRegistry
{
    private const int MaximumCursors = 128;
    private const long MaximumBufferedBytes = 16 * 1024 * 1024;
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(2);
    private static readonly Dictionary<string, Cursor> Cursors = new(StringComparer.Ordinal);
    private static readonly object Gate = new();
    private static long _bufferedBytes;

    internal static string? Issue(
        string session, SqlServerHostGeneration generation, string plan,
        string scope, IReadOnlyList<IReadOnlyList<object?>> rows, int offset, bool limitReached)
    {
        var size = JsonSerializer.SerializeToUtf8Bytes(rows).LongLength;
        if (size > 900 * 1024)
            return null;
        var token = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
        lock (Gate)
        {
            SweepLocked();
            if (Cursors.Count >= MaximumCursors || _bufferedBytes + size > MaximumBufferedBytes)
                return null;
            Cursors.Add(token, new Cursor(session, generation, plan, scope, rows, offset,
                DateTimeOffset.UtcNow + Lifetime, size, limitReached));
            _bufferedBytes += size;
            return token;
        }
    }

    internal static bool TryConsume(
        string token, string session, SqlServerHostGeneration generation,
        string plan, string scope, out IReadOnlyList<IReadOnlyList<object?>> rows, out int offset,
        out bool limitReached)
    {
        rows = Array.Empty<IReadOnlyList<object?>>(); offset = 0; limitReached = false;
        lock (Gate)
        {
            SweepLocked();
            if (!Cursors.TryGetValue(token, out var cursor) || cursor.Session != session
                || cursor.Generation != generation || cursor.Plan != plan || cursor.Scope != scope)
                return false;
            Cursors.Remove(token);
            _bufferedBytes -= cursor.Size;
            rows = cursor.Rows; offset = cursor.Offset; limitReached = cursor.LimitReached; return true;
        }
    }

    internal static void RevokeSession(string session)
    {
        lock (Gate)
        {
            foreach (var token in Cursors.Where(entry => entry.Value.Session == session).Select(entry => entry.Key).ToArray())
                RemoveLocked(token);
        }
    }

    internal static void RevokeToken(string token)
    {
        lock (Gate) RemoveLocked(token);
    }

    private static void SweepLocked()
    {
        foreach (var token in Cursors.Where(entry => entry.Value.ExpiresAt <= DateTimeOffset.UtcNow)
                     .Select(entry => entry.Key).ToArray()) RemoveLocked(token);
    }

    private static void RemoveLocked(string token)
    {
        if (Cursors.Remove(token, out var removed)) _bufferedBytes -= removed.Size;
    }

    private sealed record Cursor(string Session, SqlServerHostGeneration Generation, string Plan,
        string Scope, IReadOnlyList<IReadOnlyList<object?>> Rows, int Offset, DateTimeOffset ExpiresAt,
        long Size, bool LimitReached);
}
