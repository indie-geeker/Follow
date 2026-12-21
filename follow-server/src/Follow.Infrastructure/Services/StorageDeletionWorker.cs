using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

public sealed class StorageDeletionWorker : BackgroundService
{
    public const int MaxRetryAttempts = 20;
    public const int MaxLastErrorLength = 2048;
    public static readonly TimeSpan CompletedRetention = TimeSpan.FromDays(30);

    private readonly IServiceScopeFactory _scopeFactory;
    private readonly ILogger<StorageDeletionWorker> _logger;

    public StorageDeletionWorker(
        IServiceScopeFactory scopeFactory,
        ILogger<StorageDeletionWorker> logger)
    {
        _scopeFactory = scopeFactory;
        _logger = logger;
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
            while (!stoppingToken.IsCancellationRequested)
            {
                var processed = 0;
                try
                {
                    await using var scope = _scopeFactory.CreateAsyncScope();
                    var context = scope.ServiceProvider.GetRequiredService<FollowDbContext>();
                    var storage = scope.ServiceProvider.GetRequiredService<IStorageService>();
                    processed = await ProcessPendingAsync(
                        context,
                        storage,
                        DateTime.UtcNow,
                        _logger,
                        stoppingToken);
                }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                {
                    break;
                }
                catch (Exception exception)
                {
                    _logger.LogError(exception, "Storage deletion worker iteration failed");
                }

                // Drain full batches immediately instead of sleeping 30s between every 50 jobs.
                if (processed < 50)
                    await Task.Delay(TimeSpan.FromSeconds(30), stoppingToken);
            }
    }

    public static async Task<int> ProcessPendingAsync(
        FollowDbContext context,
        IStorageService storage,
        DateTime now,
        ILogger logger,
        CancellationToken cancellationToken = default)
    {
        var jobs = await context.StorageDeletionJobs
            .Where(job => job.CompletedAt == null &&
                          job.AttemptCount < MaxRetryAttempts &&
                          job.NextAttemptAt <= now)
            .OrderBy(job => job.NextAttemptAt)
            .ThenBy(job => job.Id)
            .Take(50)
            .ToListAsync(cancellationToken);

        var jobIds = jobs.Select(job => job.Id).ToArray();
        var revisionsByJobId = jobIds.Length == 0
            ? new Dictionary<Guid, List<TrackAudioRevision>>()
            : (await context.TrackAudioRevisions
                    .Where(candidate => candidate.StorageDeletionJobId.HasValue &&
                                        jobIds.Contains(candidate.StorageDeletionJobId.Value))
                    .ToListAsync(cancellationToken))
                .GroupBy(candidate => candidate.StorageDeletionJobId!.Value)
                .ToDictionary(group => group.Key, group => group.ToList());

        foreach (var job in jobs)
        {
            revisionsByJobId.TryGetValue(job.Id, out var revisions);
            try
            {
                if (!StorageDeletionQueue.IsManagedObjectPath(job.ObjectPath))
                    throw new InvalidOperationException("拒绝删除非受管对象路径");

                if (!await storage.DeleteFileAsync(job.ObjectPath))
                    throw new InvalidOperationException("对象存储删除失败");

                job.CompletedAt = now;
                job.LastError = null;
                if (revisions != null)
                {
                    foreach (var revision in revisions)
                        revision.CleanupStatus = TrackAudioRevisionCleanupStatus.Completed;
                }
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception exception)
            {
                job.AttemptCount++;
                job.LastError = TruncateError(exception.Message);
                if (job.AttemptCount >= MaxRetryAttempts)
                {
                    logger.LogError(
                        exception,
                        "Storage deletion job {JobId} reached max retry attempts ({MaxAttempts}) and was dead-lettered",
                        job.Id,
                        MaxRetryAttempts);
                }
                else
                {
                    var delaySeconds = Math.Min(3600, 5 * Math.Pow(2, job.AttemptCount - 1));
                    job.NextAttemptAt = now.AddSeconds(delaySeconds);
                    logger.LogWarning(
                        exception,
                        "Storage deletion job {JobId} failed on attempt {Attempt}",
                        job.Id,
                        job.AttemptCount);
                }

                if (revisions != null)
                {
                    foreach (var revision in revisions)
                        revision.CleanupStatus = TrackAudioRevisionCleanupStatus.Failed;
                }
            }
        }

        if (jobs.Count > 0)
            await context.SaveChangesAsync(cancellationToken);

        await PruneCompletedJobsAsync(context, now, cancellationToken);
        return jobs.Count;
    }

    private static async Task PruneCompletedJobsAsync(
        FollowDbContext context,
        DateTime now,
        CancellationToken cancellationToken)
    {
        var pruneCutoff = now - CompletedRetention;
        if (context.Database.IsRelational())
        {
            await context.StorageDeletionJobs
                .Where(job => job.CompletedAt != null && job.CompletedAt < pruneCutoff)
                .ExecuteDeleteAsync(cancellationToken);
            return;
        }

        var expiredJobs = await context.StorageDeletionJobs
            .Where(job => job.CompletedAt != null && job.CompletedAt < pruneCutoff)
            .ToListAsync(cancellationToken);
        if (expiredJobs.Count > 0)
        {
            context.StorageDeletionJobs.RemoveRange(expiredJobs);
            await context.SaveChangesAsync(cancellationToken);
        }
    }

    private static string TruncateError(string? message)
    {
        if (string.IsNullOrEmpty(message)) return string.Empty;
        return message.Length <= MaxLastErrorLength
            ? message
            : message[..MaxLastErrorLength];
    }
}
