using System.Text;
using System.Text.Json;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

namespace Follow.Infrastructure.Services;

public sealed record LyricsBackfillResult(int Matched, int Processed, int Remaining);

public sealed class LyricsBackfillGate
{
    internal SemaphoreSlim Semaphore { get; } = new(1);
}

public sealed class TrackLyricsService(
    FollowDbContext db, IStorageService storage, StorageDeletionQueue deletionQueue,
    LibraryRuntimeSettings library, LrcLibClient client, IOptions<LrcLibOptions> options, LyricsBackfillGate gate,
    ILogger<TrackLyricsService>? logger = null)
{
    private readonly ILogger<TrackLyricsService> _logger = logger ?? NullLogger<TrackLyricsService>.Instance;
    public async Task<(Track? Track, LyricsText? Sidecar)> ResolveAsync(Guid id, CancellationToken token)
    {
        var track = await db.Tracks.AsNoTracking().SingleOrDefaultAsync(row => row.Id == id, token);
        var sidecar = track == null || track.LyricsSource is "manual" ||
            (track.LyricsUrl != null && track.LyricsSource == null)
            ? null : await ReadSidecarAsync(track, token);
        return (track, sidecar);
    }

    public async Task<IReadOnlyList<LrcLibCandidate>> SearchAsync(Guid id, string? title, string? artist, CancellationToken token)
    {
        var track = await LoadTrackAsync(id, token);
        return (await client.SearchAsync(title ?? track.Title, artist ?? track.Artist?.Name, token))
            .Take(20).ToArray();
    }

    public async Task ApplyAsync(Guid id, long candidateId, bool replace, CancellationToken token)
    {
        var track = await LoadTrackAsync(id, token);
        if (!replace && (track.LyricsUrl != null || await ReadSidecarAsync(track, token) != null))
            throw new DomainConflictException("该曲目已有歌词，请确认替换后再保存。");
        var candidate = await client.GetAsync(candidateId, token)
            ?? throw new DomainNotFoundException("LRCLIB 歌词已不可用。");
        var text = CandidateText(candidate);
        if (text == null && !candidate.Instrumental)
            throw new DomainValidationException("候选项没有可用的歌词。");
        // An explicit administrator replacement is a manual choice and takes precedence over sidecars.
        await SaveAsync(track, text, replace ? "manual" : "lrclib", candidate.Instrumental, token);
    }

    public async Task DeleteAsync(Guid id, CancellationToken token)
    {
        var track = await LoadTrackAsync(id, token);
        await SaveAsync(track, null, null, false, token);
    }

    public async Task<int> BackfillAsync(int limit, CancellationToken token) =>
        (await BackfillBatchAsync(limit, token)).Matched;

    public async Task<LyricsBackfillResult> BackfillBatchAsync(int limit, CancellationToken token)
    {
        if (!client.Enabled) throw new DomainConflictException("当前未启用 LRCLIB。");
        if (!await gate.Semaphore.WaitAsync(0, token))
            throw new DomainConflictException("歌词补全任务正在运行。");
        try
        {
            var retryBefore = DateTime.UtcNow.AddDays(-Math.Clamp(options.Value.RetryNotFoundAfterDays, 1, 365));
            var eligibleQuery = db.Tracks
                .Where(row => row.LyricsUrl == null && row.ArtistId != null && row.DurationSeconds > 0 &&
                    row.MissingSince == null && row.LyricsSource == null && !row.LyricsInstrumental &&
                    (row.LyricsLastAttemptedAt == null || row.LyricsLastAttemptedAt < retryBefore));
            var totalEligible = await eligibleQuery.CountAsync(token);
            var tracks = await eligibleQuery.Include(row => row.Artist).Include(row => row.Album)
                .OrderBy(row => row.LyricsLastAttemptedAt == null ? 0 : 1).ThenBy(row => row.LyricsLastAttemptedAt)
                .ThenBy(row => row.Id).Take(limit).ToListAsync(token);
            var matched = 0;
            var delayMs = Math.Clamp(options.Value.BackfillDelayMilliseconds, 0, 10_000);
            for (var index = 0; index < tracks.Count; index++)
            {
                var track = tracks[index];
                token.ThrowIfCancellationRequested();
                var sidecar = await ReadSidecarAsync(track, token);
                LrcLibCandidate? candidate;
                try
                {
                    candidate = sidecar == null ? await client.MatchAsync(track.Title, track.Artist!.Name,
                        track.Album?.Title, track.ExactDurationMilliseconds ?? track.DurationSeconds * 1000L, token) : null;
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested)
                {
                    throw;
                }
                catch (DomainConflictException)
                {
                    // Upstream rate-limit or service-unavailable circuit breaker: stop batch early.
                    throw;
                }
                catch (Exception ex) when (ex is HttpRequestException or JsonException or TaskCanceledException or TimeoutException)
                {
                    // Stamp attempt timestamp so a single poison-pill track cannot stall the backfill queue.
                    _logger.LogWarning(ex, "LRCLIB lookup failed for track {TrackId}; advancing backfill cursor.", track.Id);
                    await StampBackfillAttemptAsync(track.Id, token);
                    continue;
                }
                var text = candidate == null ? null : CandidateText(candidate);
                var instrumental = sidecar == null && candidate?.Instrumental == true;
                if (await SaveBackfillAsync(track.Id, text, instrumental, token) && (text != null || instrumental))
                    matched++;
                if (sidecar == null && delayMs > 0 && index + 1 < tracks.Count)
                    await Task.Delay(delayMs, token);
            }
            return new LyricsBackfillResult(matched, tracks.Count, Math.Max(0, totalEligible - tracks.Count));
        }
        finally { gate.Semaphore.Release(); }
    }

    private async Task StampBackfillAttemptAsync(Guid id, CancellationToken token)
    {
        var now = DateTime.UtcNow;
        if (db.Database.IsRelational())
        {
            await db.Tracks.Where(row => row.Id == id && row.LyricsUrl == null && row.LyricsSource == null)
                .ExecuteUpdateAsync(update => update.SetProperty(row => row.LyricsLastAttemptedAt, now), token);
            return;
        }
        var entity = await db.Tracks.FindAsync([id], token);
        if (entity != null && entity.LyricsUrl == null && entity.LyricsSource == null)
        {
            entity.LyricsLastAttemptedAt = now;
            await db.SaveChangesAsync(token);
        }
    }

    private async Task<bool> SaveBackfillAsync(Guid id, LyricsText? text, bool instrumental, CancellationToken token)
    {
        var path = await UploadAsync(id, text, token);
        var now = DateTime.UtcNow;
        try
        {
            if (db.Database.IsRelational())
            {
                var count = await db.Tracks.Where(row => row.Id == id && row.LyricsUrl == null && row.LyricsSource == null)
                    .ExecuteUpdateAsync(update => update
                        .SetProperty(row => row.LyricsUrl, path)
                        .SetProperty(row => row.LyricsFormat, Format(text))
                        .SetProperty(row => row.LyricsSource, text != null || instrumental ? "lrclib" : null)
                        .SetProperty(row => row.LyricsInstrumental, instrumental)
                        .SetProperty(row => row.LyricsLastAttemptedAt, now), token);
                if (count != 0) return true;
            }
            else
            {
                var entity = await db.Tracks.FindAsync([id], token);
                if (entity != null && entity.LyricsUrl == null && entity.LyricsSource == null)
                {
                    entity.LyricsUrl = path;
                    entity.LyricsFormat = Format(text);
                    entity.LyricsSource = text != null || instrumental ? "lrclib" : null;
                    entity.LyricsInstrumental = instrumental;
                    entity.LyricsLastAttemptedAt = now;
                    await db.SaveChangesAsync(token);
                    return true;
                }
            }
        }
        catch
        {
            if (path != null) await deletionQueue.CompensateUploadAsync(storage, path);
            throw;
        }
        if (path != null) await deletionQueue.CompensateUploadAsync(storage, path);
        return false;
    }

    private async Task SaveAsync(Track track, LyricsText? text, string? source, bool instrumental, CancellationToken token)
    {
        var oldPath = track.LyricsUrl;
        var path = await UploadAsync(track.Id, text, token);
        track.LyricsUrl = path;
        track.LyricsFormat = Format(text);
        track.LyricsSource = source;
        track.LyricsInstrumental = instrumental;
        track.LyricsLastAttemptedAt = source == "lrclib" ? DateTime.UtcNow : null;
        deletionQueue.TryEnqueue(oldPath);
        try { await db.SaveChangesAsync(token); }
        catch
        {
            if (path != null) await deletionQueue.CompensateUploadAsync(storage, path);
            throw;
        }
    }

    private async Task<string?> UploadAsync(Guid id, LyricsText? text, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if (text == null) return null;
        using var stream = new MemoryStream(Encoding.UTF8.GetBytes(text.Content), false);
        return await storage.UploadFileAsync(stream, "lyrics.lrc", "text/plain; charset=utf-8", $"lyrics/{id}");
    }

    private Task<LyricsText?> ReadSidecarAsync(Track track, CancellationToken token) =>
        library.IsDirectMode && track.AudioStorageKind == AudioStorageKind.ExternalLibrary
            ? SidecarLyrics.ReadForAudioAsync(library.DirectRoot, track.ExternalRelativePath, library.MaximumRelativePathLength, token)
            : Task.FromResult<LyricsText?>(null);

    private LyricsText? CandidateText(LrcLibCandidate candidate) =>
        candidate.Instrumental ? null : LyricsText.Normalize(candidate.SyncedLyrics, false) ??
            (options.Value.AllowPlainTextFallback ? LyricsText.Normalize(candidate.PlainLyrics) : null);

    private async Task<Track> LoadTrackAsync(Guid id, CancellationToken token) =>
        await db.Tracks.Include(row => row.Artist).Include(row => row.Album).SingleOrDefaultAsync(row => row.Id == id, token)
        ?? throw new DomainNotFoundException("曲目不存在。");

    private static string? Format(LyricsText? text) => text == null ? null : text.IsSynced ? "synced" : "plain";
}
