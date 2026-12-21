using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Infrastructure.Options;
using Follow.Shared.DTOs;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

public sealed class DirectLibrarySyncWorker(
    IServiceScopeFactory scopeFactory,
    LibraryRuntimeSettings settings,
    ILogger<DirectLibrarySyncWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!settings.IsDirectMode) return;

        var interval = TimeSpan.FromMinutes(settings.ScanIntervalMinutes);
        var startupPending = settings.EnableStartupScan;
        var nextScheduled = DateTime.UtcNow + interval;
        var recovered = false;
        using var poll = new PeriodicTimer(TimeSpan.FromSeconds(2));
        do
        {
            try
            {
                await using var scope = scopeFactory.CreateAsyncScope();
                var sync = scope.ServiceProvider.GetRequiredService<DirectLibrarySyncService>();
                if (!recovered)
                {
                    await sync.RecoverInterruptedRunsAsync(stoppingToken);
                    recovered = true;
                }

                var now = DateTime.UtcNow;
                if (startupPending || (interval > TimeSpan.Zero && now >= nextScheduled))
                {
                    try
                    {
                        await sync.EnqueueAsync(startupPending ? LibrarySyncTrigger.Startup : LibrarySyncTrigger.Scheduled,
                            null, new TriggerLibrarySyncRequest(), stoppingToken);
                    }
                    catch (DomainConflictException)
                    {
                        // An existing queued run already covers this scan.
                    }
                    startupPending = false;
                    nextScheduled = now + interval;
                }

                await sync.ProcessNextQueuedAsync(stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception ex)
            {
                logger.LogWarning(ex, "Direct library sync worker will retry");
            }
        } while (await poll.WaitForNextTickAsync(stoppingToken));
    }
}
