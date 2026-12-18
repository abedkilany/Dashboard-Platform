namespace DashboardPlatform.Connectors.SqlServer.Host;

internal static class Program
{
    public static async Task<int> Main()
    {
        using var shutdown = new CancellationTokenSource();
        using var writerGate = new SemaphoreSlim(1, 1);
        var output = Console.OpenStandardOutput();
        var dispatcher = new HostRequestDispatcher(output, writerGate, shutdown.Token);
        try
        {
            var input = Console.OpenStandardInput();
            while (true)
            {
                var frame = await HostFrameProtocol.ReadFrameAsync(input, shutdown.Token)
                    .ConfigureAwait(false);
                if (frame is null) break;
                await dispatcher.AcceptFrameAsync(frame).ConfigureAwait(false);
            }
            await dispatcher.CompleteAsync().ConfigureAwait(false);
            return 0;
        }
        catch (Exception)
        {
            // The private host emits no parser/provider details to stderr.
            shutdown.Cancel();
            dispatcher.CancelActive();
            try { await dispatcher.CompleteAsync().ConfigureAwait(false); }
            catch (Exception) { /* process is exiting */ }
            return 2;
        }
        finally
        {
            shutdown.Cancel();
            dispatcher.CancelActive();
        }
    }
}
