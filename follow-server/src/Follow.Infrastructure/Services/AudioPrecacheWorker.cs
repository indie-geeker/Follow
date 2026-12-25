using System.Collections.Concurrent;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

public enum PrecacheTrackState { Pending, Converting, Cached, NotNeeded, Missing, NoSpace, Failed }

public enum PrecacheState { Idle, Checking, Converting, LibraryOffline, StorageUnavailable, DiskFull }

/// <param name="Bytes">Measured size once converted, an estimate before.</param>
public sealed record PrecacheTrackStatus(PrecacheTrackState State, long Bytes = 0, string? Error = null);

/// <param name="Listed">Chosen by an administrator, not only through favorites.</param>
public sealed record PrecacheTrack(Guid TrackId, bool Listed, int FavoriteCount);

public sealed record PrecacheSettings(long? MaxCacheBytes, bool Favorites, IReadOnlyList<string> Qualities);

/// <summary>
/// Keeps the listed and favorited tracks converted. It compares what should be cached with what is,
/// so restarts, replaced files, evictions, and a drive that comes back all need no special handling.
/// </summary>
public sealed class AudioPrecacheWorker(
    IServiceScopeFactory scopes,
    AudioTranscodeCache cache,
    StorageRuntimeSettings storage,
    ILogger<AudioPrecacheWorker> logger) : BackgroundService
{
    /// <summary>The rest of the cache is left to whatever listeners happen to play.</summary>
    public const double BudgetShare = 0.8;
    internal const long MinimumFreeDiskBytes = 1L << 30;
    private static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(1);
    private static readonly TimeSpan FullCheckInterval = TimeSpan.FromMinutes(30);
    private static readonly TimeSpan DiskFullInterval = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan FailureInterval = TimeSpan.FromHours(1);

    /// <summary>An unreachable object store may never answer instead of refusing the connection.</summary>
    internal TimeSpan SourceTimeout { get; init; } = TimeSpan.FromSeconds(15);

    private readonly SemaphoreSlim _wake = new(0, 1);
    private readonly ConcurrentDictionary<string, DateTime> _failures = new(StringComparer.Ordinal);
    private volatile ConcurrentDictionary<Guid, PrecacheTrackStatus> _tracks = new();
    private volatile int _state;
    private int _requested;

    public PrecacheState State => (PrecacheState)_state;

    public PrecacheTrackStatus StatusOf(Guid trackId) =>
        _tracks.TryGetValue(trackId, out var status) ? status : new PrecacheTrackStatus(PrecacheTrackState.Pending);

    public static long BudgetFor(long maxCacheBytes) => (long)(maxCacheBytes * BudgetShare);

    /// <summary>Looks at everything again now, optionally including tracks that failed recently.</summary>
    public void RequestCheck(bool retryFailed = false)
    {
        if (retryFailed) _failures.Clear();
        Interlocked.Exchange(ref _requested, 1);
        try { _wake.Release(); }
        catch (SemaphoreFullException) { }
    }

    public static async Task<PrecacheSettings> LoadSettingsAsync(FollowDbContext db, CancellationToken token)
    {
        var row = await db.AudioCacheSettings.AsNoTracking().SingleOrDefaultAsync(token)
            ?? new Follow.Core.Entities.AudioCacheSettings();
        return new PrecacheSettings(row.MaxCacheBytes, row.PrecacheFavorites, row.PrecacheQualities
            .Split(',', StringSplitOptions.RemoveEmptyEntries).Where(AudioTranscodeCache.Profiles.ContainsKey).ToArray());
    }

    /// <summary>Everything to keep cached, most important first: the list, then the most shared favorites.</summary>
    public static async Task<IReadOnlyList<PrecacheTrack>> LoadWantedAsync(
        FollowDbContext db, PrecacheSettings settings, CancellationToken token)
    {
        var listed = await db.AudioPrecacheTracks.AsNoTracking()
            .OrderBy(row => row.CreatedAt).ThenBy(row => row.TrackId).Select(row => row.TrackId).ToListAsync(token);
        if (!settings.Favorites)
            return listed.Select(id => new PrecacheTrack(id, true, 0)).ToArray();
        var favorites = await db.Favorites.AsNoTracking().GroupBy(row => row.TrackId)
            .Select(group => new { Id = group.Key, Count = group.Count(), Latest = group.Max(row => row.CreatedAt) })
            .ToListAsync(token);
        var counts = favorites.ToDictionary(row => row.Id, row => row.Count);
        var known = listed.ToHashSet();
        return listed.Select(id => new PrecacheTrack(id, true, counts.GetValueOrDefault(id)))
            .Concat(favorites.Where(row => !known.Contains(row.Id))
                .OrderByDescending(row => row.Count).ThenByDescending(row => row.Latest)
                .Select(row => new PrecacheTrack(row.Id, false, row.Count)))
            .ToArray();
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!cache.Enabled) return;
        string? previous = null;
        var nextCheck = DateTime.MinValue;
        while (!stoppingToken.IsCancellationRequested)
        {
            var wait = PollInterval;
            try
            {
                if (!cache.Available)
                {
                    wait = TimeSpan.FromSeconds(2);
                }
                else
                {
                    var requested = Interlocked.Exchange(ref _requested, 0) == 1;
                    await using var scope = scopes.CreateAsyncScope();
                    var db = scope.ServiceProvider.GetRequiredService<FollowDbContext>();
                    var settings = await LoadSettingsAsync(db, stoppingToken);
                    var wanted = await LoadWantedAsync(db, settings, stoppingToken);
                    cache.SetMaxCacheBytes(settings.MaxCacheBytes);
                    var current = $"{settings.MaxCacheBytes}|{string.Join(',', settings.Qualities)}|" +
                        string.Join(',', wanted.Select(track => track.TrackId));
                    if (requested || current != previous || DateTime.UtcNow >= nextCheck)
                    {
                        previous = current;
                        await RunAsync(settings, wanted, scope.ServiceProvider, stoppingToken);
                        nextCheck = DateTime.UtcNow + State switch
                        {
                            PrecacheState.LibraryOffline or PrecacheState.StorageUnavailable => PollInterval,
                            PrecacheState.DiskFull => DiskFullInterval,
                            _ => FullCheckInterval
                        };
                    }
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { return; }
            catch (Exception ex)
            {
                _state = (int)PrecacheState.Idle;
                nextCheck = DateTime.MinValue;
                logger.LogWarning(ex, "Pre-caching was interrupted and will be tried again");
            }
            try { await _wake.WaitAsync(wait, stoppingToken); }
            catch (OperationCanceledException) { return; }
        }
    }

    /// <param name="Results">The track's result per quality, of which this conversion settles one.</param>
    private sealed record Conversion(Guid TrackId, TrackAudioMedia Media, string Quality, string Key,
        long TemporaryBytes, List<PrecacheTrackStatus> Results, int Index);

    private async Task RunAsync(PrecacheSettings settings, IReadOnlyList<PrecacheTrack> wanted,
        IServiceProvider services, CancellationToken token)
    {
        // While paused, the reason stays visible until the source is known to be back.
        if (State is PrecacheState.Idle or PrecacheState.Converting) _state = (int)PrecacheState.Checking;
        var resolver = services.GetRequiredService<ITrackMediaResolver>();
        var budget = BudgetFor(cache.MaxCacheBytes);
        long planned = 0;
        var keep = new HashSet<string>(StringComparer.Ordinal);
        var statuses = new ConcurrentDictionary<Guid, PrecacheTrackStatus>();
        var conversions = new List<Conversion>();
        foreach (var track in wanted)
        {
            if (Interrupted) return;
            TrackAudioMedia? media;
            try
            {
                media = await resolver.ResolveAudioAsync(track.TrackId, token);
            }
            catch (LibraryOfflineException)
            {
                Pause(PrecacheState.LibraryOffline);
                return;
            }
            var results = new List<PrecacheTrackStatus>();
            foreach (var quality in settings.Qualities)
            {
                if (media == null)
                {
                    results.Add(new(PrecacheTrackState.Missing));
                    break;
                }
                if (!cache.ShouldTranscode(media, quality))
                {
                    results.Add(new(PrecacheTrackState.NotNeeded));
                    continue;
                }
                string? key;
                long sourceLength;
                try
                {
                    var located = await LocateAsync(media, quality, token);
                    key = located.Key;
                    sourceLength = located.Source?.Length ?? 0;
                }
                catch (FileNotFoundException)
                {
                    results.Add(new(PrecacheTrackState.Missing));
                    break;
                }
                catch (Exception ex) when (!token.IsCancellationRequested)
                {
                    // An object store answers for all of its files at once, a folder for each of them.
                    if (IsObjectStore(media))
                    {
                        logger.LogWarning(ex, "Pre-caching waits for the object store");
                        Pause(PrecacheState.StorageUnavailable);
                        return;
                    }
                    results.Add(new(PrecacheTrackState.Failed, Error: "无法读取音频文件"));
                    continue;
                }
                if (key == null)
                {
                    results.Add(new(PrecacheTrackState.Failed, Error: "音频文件缺少版本信息"));
                    continue;
                }
                var cached = cache.GetCachedLength(key);
                if (cached == null && _failures.TryGetValue(key, out var retryAt) && retryAt > DateTime.UtcNow)
                {
                    results.Add(new(PrecacheTrackState.Failed, Error: "转码失败"));
                    continue;
                }
                var bytes = cached ?? Estimate(media, quality);
                if (planned + bytes > budget)
                {
                    results.Add(new(PrecacheTrackState.NoSpace, bytes));
                    continue;
                }
                planned += bytes;
                keep.Add(key);
                if (cached == null)
                    conversions.Add(new(track.TrackId, media, quality, key,
                        bytes + (cache.NeedsSourceCopy(media) ? sourceLength : 0), results, results.Count));
                results.Add(new(cached == null ? PrecacheTrackState.Pending : PrecacheTrackState.Cached, bytes));
            }
            statuses[track.TrackId] = Summarize(results);
        }

        _tracks = statuses;
        cache.SetPinned(keep);
        // A lowered limit applies now, after it is known which files matter most.
        cache.RunMaintenancePass();

        foreach (var item in conversions)
        {
            if (Interrupted) return;
            if (cache.GetUsage().FreeDiskBytes is { } free && free - item.TemporaryBytes < MinimumFreeDiskBytes)
            {
                Pause(PrecacheState.DiskFull);
                return;
            }
            _state = (int)PrecacheState.Converting;
            _tracks[item.TrackId] = Summarize(item.Results) with { State = PrecacheTrackState.Converting };
            try
            {
                await cache.PrecacheAsync(item.Media, item.Quality, token);
                if (cache.GetCachedLength(item.Key) is not { } length)
                {
                    // The file was replaced while it waited, so its conversion has another key by now.
                    Settle(item, item.Results[item.Index]);
                    RequestCheck();
                    return;
                }
                _failures.TryRemove(item.Key, out _);
                Settle(item, new(PrecacheTrackState.Cached, length));
            }
            catch (Exception ex) when (!token.IsCancellationRequested)
            {
                switch (await FindCauseAsync(item, resolver, token))
                {
                    case FailureCause.LibraryOffline:
                        Pause(PrecacheState.LibraryOffline);
                        break;
                    case FailureCause.StorageUnavailable:
                        Pause(PrecacheState.StorageUnavailable);
                        break;
                    case FailureCause.Replaced:
                        RequestCheck();
                        break;
                    default:
                        logger.LogWarning(ex, "Could not pre-cache track {TrackId}", item.TrackId);
                        _failures[item.Key] = DateTime.UtcNow + FailureInterval;
                        Settle(item, new(PrecacheTrackState.Failed,
                            Error: ex is OperationCanceledException ? "转码超时" : "转码失败"));
                        continue;
                }
                Settle(item, item.Results[item.Index]);
                return;
            }
        }
        _state = (int)PrecacheState.Idle;
    }

    private async Task<(string? Key, StorageObjectMetadata? Source)> LocateAsync(
        TrackAudioMedia media, string quality, CancellationToken token)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(SourceTimeout);
        return await cache.LocateAsync(media, quality, deadline.Token);
    }

    private bool Interrupted => Volatile.Read(ref _requested) == 1;

    private bool IsObjectStore(TrackAudioMedia media) =>
        storage.Provider == StorageProviderKind.Minio && media.ManagedObjectPath != null;

    private enum FailureCause { Track, Replaced, LibraryOffline, StorageUnavailable }

    /// <summary>Tells a file that cannot be converted from one that is out of reach for now.</summary>
    private async Task<FailureCause> FindCauseAsync(
        Conversion item, ITrackMediaResolver resolver, CancellationToken token)
    {
        try
        {
            if (await resolver.ResolveAudioAsync(item.TrackId, token) is not { } media) return FailureCause.Replaced;
            return (await LocateAsync(media, item.Quality, token)).Key == item.Key
                ? FailureCause.Track : FailureCause.Replaced;
        }
        catch (LibraryOfflineException) { return FailureCause.LibraryOffline; }
        catch (FileNotFoundException) { return FailureCause.Replaced; }
        catch (Exception) when (!token.IsCancellationRequested)
        {
            return IsObjectStore(item.Media) ? FailureCause.StorageUnavailable : FailureCause.Track;
        }
    }

    private void Pause(PrecacheState reason) => _state = (int)reason;

    private void Settle(Conversion item, PrecacheTrackStatus result)
    {
        item.Results[item.Index] = result;
        _tracks[item.TrackId] = Summarize(item.Results);
    }

    /// <summary>One answer for all requested qualities: whatever still needs attention wins.</summary>
    private static PrecacheTrackStatus Summarize(List<PrecacheTrackStatus> results)
    {
        PrecacheTrackState[] order =
        [
            PrecacheTrackState.Failed, PrecacheTrackState.Missing, PrecacheTrackState.NoSpace,
            PrecacheTrackState.Pending, PrecacheTrackState.Cached, PrecacheTrackState.NotNeeded
        ];
        return new PrecacheTrackStatus(
            order.FirstOrDefault(state => results.Any(result => result.State == state), PrecacheTrackState.NotNeeded),
            results.Sum(result => result.Bytes),
            results.Select(result => result.Error).FirstOrDefault(error => error != null));
    }

    internal static long Estimate(TrackAudioMedia media, string quality) =>
        // kbps × ms is bits; the rest covers the container.
        (media.Facts.ExactDurationMilliseconds ?? 0) * AudioTranscodeCache.Profiles[quality] / 8 * 103 / 100 + 65536;

    public override void Dispose()
    {
        base.Dispose();
        _wake.Dispose();
    }
}
