using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Services;

/// <summary>What the admin page reads and changes about the converted-audio cache.</summary>
public sealed class AudioCacheService(
    FollowDbContext db,
    AudioTranscodeCache cache,
    AudioPrecacheWorker worker,
    StorageRuntimeSettings storage,
    LibraryRuntimeSettings library)
{
    public const long MinCacheBytes = 512L * 1024 * 1024;
    public const int MaxListedTracks = 20_000;

    public async Task<AudioCacheStatusDto> GetStatusAsync(CancellationToken token)
    {
        var settings = await AudioPrecacheWorker.LoadSettingsAsync(db, token);
        var wanted = await AudioPrecacheWorker.LoadWantedAsync(db, settings, token);
        var statuses = wanted.Select(track => worker.StatusOf(track.TrackId)).ToArray();
        var usage = cache.GetUsage();
        var limit = settings.MaxCacheBytes ?? cache.DefaultMaxCacheBytes;
        return new AudioCacheStatusDto(
            cache.Enabled,
            cache.Available,
            library.IsDirectMode ? "direct" : storage.Provider == StorageProviderKind.Local ? "local" : "minio",
            usage.Bytes,
            usage.Files,
            usage.FreeDiskBytes,
            limit,
            cache.DefaultMaxCacheBytes,
            settings.MaxCacheBytes == null,
            MinCacheBytes,
            AudioPrecacheWorker.BudgetFor(limit),
            new AudioPrecacheStatusDto(
                settings.Favorites,
                settings.Qualities,
                worker.State switch
                {
                    PrecacheState.LibraryOffline => "library-offline",
                    PrecacheState.StorageUnavailable => "storage-unavailable",
                    PrecacheState.DiskFull => "disk-full",
                    var state => state.ToString().ToLowerInvariant()
                },
                wanted.Count(track => track.Listed),
                wanted.Count(track => track.FavoriteCount > 0),
                wanted.Count,
                statuses.Sum(status => status.Bytes),
                statuses.GroupBy(status => Name(status.State)).ToDictionary(group => group.Key, group => group.Count())));
    }

    public async Task UpdateSettingsAsync(UpdateAudioCacheSettingsRequest request, CancellationToken token)
    {
        var qualities = request.PrecacheQualities?.Distinct().ToArray() ?? [];
        if (qualities.Length == 0 || qualities.Any(quality => !AudioTranscodeCache.Profiles.ContainsKey(quality)))
            throw new DomainValidationException("请至少选择一种有效的预缓存音质。");

        var row = await db.AudioCacheSettings.SingleOrDefaultAsync(token);
        if (row == null)
            db.AudioCacheSettings.Add(row = new AudioCacheSettings { Id = AudioCacheSettings.SingletonId });
        if (request.MaxCacheBytes is { } limit && limit != row.MaxCacheBytes)
        {
            if (limit < MinCacheBytes)
                throw new DomainValidationException("缓存容量不能小于 512 MB。");
            var usage = cache.GetUsage();
            if (usage.FreeDiskBytes is { } free && limit > usage.Bytes + free)
                throw new DomainValidationException(
                    $"缓存所在磁盘最多可提供 {(usage.Bytes + free) / 1073741824d:0.#} GB，请调小缓存容量。");
        }
        row.MaxCacheBytes = request.MaxCacheBytes;
        row.PrecacheFavorites = request.PrecacheFavorites;
        row.PrecacheQualities = string.Join(',', qualities);
        await db.SaveChangesAsync(token);
        worker.RequestCheck();
    }

    public async Task<AudioPrecacheTracksDto> GetTracksAsync(
        int page, int pageSize, string? state, CancellationToken token)
    {
        if (page < 1 || pageSize is < 1 or > 100)
            throw new DomainValidationException("分页参数无效。");
        var settings = await AudioPrecacheWorker.LoadSettingsAsync(db, token);
        var matching = (await AudioPrecacheWorker.LoadWantedAsync(db, settings, token))
            .Select(track => (Track: track, Status: worker.StatusOf(track.TrackId)))
            .Where(item => string.IsNullOrEmpty(state) || Name(item.Status.State) == state)
            .ToArray();
        var shown = matching.Skip((int)Math.Min((page - 1L) * pageSize, int.MaxValue)).Take(pageSize).ToArray();
        var ids = shown.Select(item => item.Track.TrackId).ToArray();
        var details = await db.Tracks.AsNoTracking().Where(track => ids.Contains(track.Id))
            .Select(track => new { track.Id, track.Title, Artist = track.Artist!.Name, Album = track.Album!.Title })
            .ToDictionaryAsync(track => track.Id, token);
        return new AudioPrecacheTracksDto(
            shown.Where(item => details.ContainsKey(item.Track.TrackId)).Select(item =>
            {
                var detail = details[item.Track.TrackId];
                return new AudioPrecacheTrackDto(detail.Id, detail.Title, detail.Artist, detail.Album,
                    item.Track.Listed, item.Track.FavoriteCount, Name(item.Status.State), item.Status.Bytes,
                    item.Status.Error);
            }).ToArray(),
            matching.Length, page, pageSize);
    }

    public async Task<AddAudioPrecacheTracksResponse> AddTracksAsync(IReadOnlyCollection<Guid>? ids, CancellationToken token)
    {
        var requested = ids?.Distinct().ToArray() ?? [];
        if (requested.Length == 0)
            throw new DomainValidationException("请选择要预缓存的歌曲。");
        if (requested.Length > MaxListedTracks)
            throw new DomainValidationException($"预缓存列表最多 {MaxListedTracks} 首。");
        var listed = (await db.AudioPrecacheTracks.Select(row => row.TrackId).ToListAsync(token)).ToHashSet();
        var existing = (await db.Tracks.Where(track => requested.Contains(track.Id))
            .Select(track => track.Id).ToListAsync(token)).ToHashSet();
        // The request's order is the order of importance.
        var added = requested.Where(id => existing.Contains(id) && !listed.Contains(id)).ToArray();
        if (listed.Count + added.Length > MaxListedTracks)
            throw new DomainConflictException($"预缓存列表最多 {MaxListedTracks} 首，当前已有 {listed.Count} 首。");
        var now = DateTime.UtcNow;
        db.AudioPrecacheTracks.AddRange(added.Select((id, index) => new AudioPrecacheTrack
        {
            // PostgreSQL keeps microseconds.
            TrackId = id, CreatedAt = now.AddMicroseconds(index)
        }));
        await db.SaveChangesAsync(token);
        if (added.Length > 0) worker.RequestCheck();
        return new AddAudioPrecacheTracksResponse(added.Length, requested.Count(listed.Contains));
    }

    /// <summary>Takes tracks off the list, all of them without an ID. Their files stay until space is needed.</summary>
    public async Task<int> RemoveTracksAsync(Guid? trackId, CancellationToken token)
    {
        var rows = await db.AudioPrecacheTracks
            .Where(row => trackId == null || row.TrackId == trackId).ToListAsync(token);
        db.AudioPrecacheTracks.RemoveRange(rows);
        await db.SaveChangesAsync(token);
        if (rows.Count > 0) worker.RequestCheck();
        return rows.Count;
    }

    public async Task<MatchTrackListResponse> MatchAsync(MatchTrackListRequest request, CancellationToken token)
    {
        if (string.IsNullOrWhiteSpace(request.Text))
            throw new DomainValidationException("歌单内容为空。");
        if (request.Text.AsSpan().Count('\n') >= TrackListMatcher.MaxLines * 2)
            throw new DomainValidationException($"歌单最多 {TrackListMatcher.MaxLines} 行，请拆分后上传。");
        var catalog = await db.Tracks.AsNoTracking().Where(track => track.MissingSince == null)
            .Select(track => new CatalogTrack(track.Id, track.Title, track.Artist!.Name, track.Album!.Title,
                track.ExternalRelativePath ?? track.OriginalFileName))
            .ToListAsync(token);
        var lines = TrackListMatcher.Match(request.Text, request.FileName, catalog);
        if (lines.Count > TrackListMatcher.MaxLines)
            throw new DomainValidationException($"歌单最多 {TrackListMatcher.MaxLines} 首，请拆分后上传。");
        return new MatchTrackListResponse(lines);
    }

    internal static string Name(PrecacheTrackState state) => state switch
    {
        PrecacheTrackState.NotNeeded => "not-needed",
        PrecacheTrackState.NoSpace => "no-space",
        _ => state.ToString().ToLowerInvariant()
    };
}
