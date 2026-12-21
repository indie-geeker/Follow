using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Track management service with audio metadata extraction
/// </summary>
public class TrackService : ITrackService
{
    private readonly FollowDbContext _context;
    private readonly IStorageService _storageService;
    private readonly StorageDeletionQueue _deletionQueue;
    private readonly ILogger<TrackService> _logger;

    public TrackService(
        FollowDbContext context,
        IStorageService storageService,
        StorageDeletionQueue deletionQueue,
        ILogger<TrackService> logger)
    {
        _context = context;
        _storageService = storageService;
        _deletionQueue = deletionQueue;
        _logger = logger;
    }

    public async Task<(List<TrackDto> Tracks, int TotalCount)> GetTracksAsync(
        int page = 1,
        int pageSize = 20,
        string? search = null,
        Guid? artistId = null,
        Guid? albumId = null,
        bool includeMissing = false,
        bool onlyMissing = false)
    {
        var offset = PaginationPolicy.GetOffset(page, pageSize);
        var query = _context.Tracks
            .AsNoTracking()
            .AsQueryable();

        if (onlyMissing)
        {
            query = query.Where(t => t.MissingSince != null);
        }
        else if (!includeMissing)
        {
            query = query.Where(t => t.MissingSince == null);
        }

        if (!string.IsNullOrWhiteSpace(search))
        {
            var searchLower = search.ToLower();
            query = query.Where(t =>
                t.Title.ToLower().Contains(searchLower) ||
                (t.Artist != null && t.Artist.Name.ToLower().Contains(searchLower)) ||
                (t.Album != null && t.Album.Title.ToLower().Contains(searchLower)));
        }

        if (artistId.HasValue)
        {
            query = query.Where(t => t.ArtistId == artistId.Value);
        }

        if (albumId.HasValue)
        {
            query = query.Where(t => t.AlbumId == albumId.Value);
        }

        var totalCount = await query.CountAsync();

        var ordered = albumId.HasValue
            ? query
                .OrderBy(t => t.DiscNumber ?? int.MaxValue)
                .ThenBy(t => t.TrackNumber ?? int.MaxValue)
                .ThenBy(t => t.Title)
                .ThenBy(t => t.Id)
            : query
                .OrderByDescending(t => t.CreatedAt)
                .ThenBy(t => t.Id);

        var tracks = await ordered
            .Skip(offset)
            .Take(pageSize)
            .Select(t => new TrackDto(
                t.Id,
                t.Title,
                t.DurationSeconds,
                t.CoverUrl,
                t.LyricsUrl,
                t.BitRate,
                t.Format,
                t.Artist != null ? new ArtistDto(t.Artist.Id, t.Artist.Name, t.Artist.CoverUrl, t.Artist.Bio) : null,
                t.Album != null ? new AlbumDto(t.Album.Id, t.Album.Title, t.Album.Year, t.Album.CoverUrl, null) : null,
                t.CreatedAt, t.MissingSince,
                t.AudioStorageKind == Follow.Core.Entities.AudioStorageKind.ExternalLibrary,
                t.LyricsInstrumental, t.LyricsFormat,
                t.Codec, t.IsLossless, t.SampleRateHz, t.BitDepth, t.BitRateKbps,
                TrackAudioVersion.Create(t.ContentSha256, t.FilePath, t.FileSizeBytes, t.ExternalFileModifiedAt),
                t.TrackNumber, t.DiscNumber, t.MetadataLocked))
            .ToListAsync();

        return (tracks, totalCount);
    }

    public async Task<List<TrackDto>> GetTracksByIdsAsync(
        IReadOnlyCollection<Guid> ids,
        CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(ids);
        var distinctIds = ids.Where(id => id != Guid.Empty).Distinct().ToArray();
        if (distinctIds.Length == 0)
            return [];
        if (distinctIds.Length > PaginationPolicy.MaximumPageSize)
            throw new DomainValidationException($"单次最多查询 {PaginationPolicy.MaximumPageSize} 首曲目");

        return await _context.Tracks
            .AsNoTracking()
            .Where(t => distinctIds.Contains(t.Id))
            .Select(t => new TrackDto(
                t.Id,
                t.Title,
                t.DurationSeconds,
                t.CoverUrl,
                t.LyricsUrl,
                t.BitRate,
                t.Format,
                t.Artist != null ? new ArtistDto(t.Artist.Id, t.Artist.Name, t.Artist.CoverUrl, t.Artist.Bio) : null,
                t.Album != null ? new AlbumDto(t.Album.Id, t.Album.Title, t.Album.Year, t.Album.CoverUrl, null) : null,
                t.CreatedAt, t.MissingSince,
                t.AudioStorageKind == Follow.Core.Entities.AudioStorageKind.ExternalLibrary,
                t.LyricsInstrumental, t.LyricsFormat,
                t.Codec, t.IsLossless, t.SampleRateHz, t.BitDepth, t.BitRateKbps,
                TrackAudioVersion.Create(t.ContentSha256, t.FilePath, t.FileSizeBytes, t.ExternalFileModifiedAt),
                t.TrackNumber, t.DiscNumber, t.MetadataLocked))
            .ToListAsync(cancellationToken);
    }

    public async Task<bool> UnlockTrackMetadataAsync(
        Guid id,
        CancellationToken cancellationToken = default)
    {
        var track = await _context.Tracks.FindAsync([id], cancellationToken);
        if (track == null) return false;
        if (!track.MetadataLocked) return true;
        track.MetadataLocked = false;
        try
        {
            await _context.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateConcurrencyException ex)
        {
            throw new DomainConflictException("曲目状态已变更，请刷新后重试", ex);
        }
        return true;
    }

    public async Task<int> PurgeMissingDirectTracksAsync(
        CancellationToken cancellationToken = default)
    {
        var deletedTotal = 0;
        while (true)
        {
            var batch = await _context.Tracks
                .Where(t => t.AudioStorageKind == AudioStorageKind.ExternalLibrary && t.MissingSince != null)
                .OrderBy(t => t.Id)
                .Take(50)
                .ToListAsync(cancellationToken);
            if (batch.Count == 0)
                break;

            var batchIds = batch.Select(t => t.Id).ToHashSet();
            var candidateCovers = new HashSet<string>(StringComparer.Ordinal);
            foreach (var track in batch)
            {
                // ExternalLibrary source files are read-only and never queued for deletion.
                _context.Tracks.Remove(track);
                _deletionQueue.TryEnqueue(track.LyricsUrl);
                if (!string.IsNullOrWhiteSpace(track.CoverUrl))
                    candidateCovers.Add(track.CoverUrl);
            }

            foreach (var coverUrl in candidateCovers)
            {
                await _deletionQueue.TryEnqueueCoverIfUnreferencedAsync(
                    coverUrl,
                    excludingTrackIds: batchIds,
                    cancellationToken: cancellationToken);
            }

            await _context.SaveChangesAsync(cancellationToken);
            deletedTotal += batch.Count;
            _context.ChangeTracker.Clear();
        }

        if (deletedTotal > 0)
            _logger.LogInformation("Purged {Count} missing direct-library track index records", deletedTotal);

        return deletedTotal;
    }

    public async Task<TrackDto?> GetTrackByIdAsync(Guid id)
    {
        return await _context.Tracks
            .AsNoTracking()
            .Where(t => t.Id == id)
            .Select(t => new TrackDto(
                t.Id,
                t.Title,
                t.DurationSeconds,
                t.CoverUrl,
                t.LyricsUrl,
                t.BitRate,
                t.Format,
                t.Artist != null ? new ArtistDto(t.Artist.Id, t.Artist.Name, t.Artist.CoverUrl, t.Artist.Bio) : null,
                t.Album != null ? new AlbumDto(t.Album.Id, t.Album.Title, t.Album.Year, t.Album.CoverUrl, null) : null,
                t.CreatedAt, t.MissingSince,
                t.AudioStorageKind == Follow.Core.Entities.AudioStorageKind.ExternalLibrary,
                t.LyricsInstrumental, t.LyricsFormat,
                t.Codec, t.IsLossless, t.SampleRateHz, t.BitDepth, t.BitRateKbps,
                TrackAudioVersion.Create(t.ContentSha256, t.FilePath, t.FileSizeBytes, t.ExternalFileModifiedAt),
                t.TrackNumber, t.DiscNumber, t.MetadataLocked))
            .FirstOrDefaultAsync();
    }

    public async Task<TrackDto?> UpdateTrackAsync(Guid id, UpdateTrackRequest request)
    {
        var track = await _context.Tracks
            .Include(t => t.Artist)
            .Include(t => t.Album)
            .FirstOrDefaultAsync(t => t.Id == id);

        if (track == null) return null;

        string? normalizedTitle = null;
        if (request.Title != null)
        {
            normalizedTitle = request.Title.Trim();
            if (string.IsNullOrEmpty(normalizedTitle))
                throw new DomainValidationException("曲目标题不能为空");
            if (normalizedTitle.Length > 512)
                throw new DomainValidationException("曲目标题不能超过 512 个字符");
        }

        if (request.ArtistId.HasValue &&
            !await _context.Artists.AsNoTracking().AnyAsync(artist => artist.Id == request.ArtistId.Value))
        {
            throw new DomainValidationException("指定的艺术家不存在");
        }

        if (request.AlbumId.HasValue &&
            !await _context.Albums.AsNoTracking().AnyAsync(album => album.Id == request.AlbumId.Value))
        {
            throw new DomainValidationException("指定的专辑不存在");
        }

        if (track.AudioStorageKind == AudioStorageKind.ExternalLibrary &&
            ((normalizedTitle != null && !string.Equals(normalizedTitle, track.Title, StringComparison.Ordinal)) ||
             request.ArtistId != track.ArtistId ||
             request.AlbumId != track.AlbumId))
            track.MetadataLocked = true;

        if (normalizedTitle != null)
            track.Title = normalizedTitle;

        track.ArtistId = request.ArtistId;
        track.AlbumId = request.AlbumId;

        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException ex)
        {
            throw new DomainConflictException("曲目状态已变更，请刷新后重试", ex);
        }

        // Reload with navigation properties
        await _context.Entry(track).Reference(t => t.Artist).LoadAsync();
        await _context.Entry(track).Reference(t => t.Album).LoadAsync();

        return MapToDto(track, track.Artist, track.Album);
    }

    public async Task<bool> DeleteTrackAsync(Guid id)
    {
        var track = await _context.Tracks.FindAsync(id);
        if (track == null) return false;

        if (track.AudioStorageKind == AudioStorageKind.ExternalLibrary && track.MissingSince == null)
            throw new DomainConflictException("直读模式仅允许清理已缺失的曲目索引。");

        // Direct-read external library files are strictly read-only and must NEVER be queued for deletion.
        if (track.AudioStorageKind == AudioStorageKind.ManagedObject)
        {
            _deletionQueue.Enqueue(track.FilePath);
        }
        await _deletionQueue.TryEnqueueCoverIfUnreferencedAsync(track.CoverUrl, excludingTrackId: track.Id);
        _deletionQueue.TryEnqueue(track.LyricsUrl);
        _context.Tracks.Remove(track);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException ex)
        {
            throw new DomainConflictException("曲目状态已变更，请刷新后重试", ex);
        }

        _logger.LogInformation("Deleted track: {TrackId}", id);
        return true;
    }

    public async Task<StoredObjectDescriptor?> GetTrackObjectAsync(Guid id)
    {
        var track = await _context.Tracks
            .AsNoTracking()
            .FirstOrDefaultAsync(item => item.Id == id);
        return track == null
            ? null
            : new StoredObjectDescriptor(track.FilePath, GetContentType(track.Format));
    }

    private static TrackDto MapToDto(Track track, Artist? artist, Album? album)
    {
        return new TrackDto(
            track.Id,
            track.Title,
            track.DurationSeconds,
            track.CoverUrl,
            track.LyricsUrl,
            track.BitRate,
            track.Format,
            artist != null ? new ArtistDto(artist.Id, artist.Name, artist.CoverUrl, artist.Bio) : null,
            album != null ? new AlbumDto(album.Id, album.Title, album.Year, album.CoverUrl, null) : null,
            track.CreatedAt, track.MissingSince,
                track.AudioStorageKind == Follow.Core.Entities.AudioStorageKind.ExternalLibrary,
                track.LyricsInstrumental, track.LyricsFormat,
                track.Codec, track.IsLossless, track.SampleRateHz, track.BitDepth, track.BitRateKbps,
                TrackAudioVersion.Create(track.ContentSha256, track.FilePath, track.FileSizeBytes, track.ExternalFileModifiedAt),
                track.TrackNumber, track.DiscNumber, track.MetadataLocked);
    }

    private static string GetContentType(string? format)
    {
        return format?.ToLower() switch
        {
            "mp3" => "audio/mpeg",
            "flac" => "audio/flac",
            "wav" => "audio/wav",
            "aiff" or "aif" => "audio/aiff",
            "aac" => "audio/aac",
            "ogg" or "opus" => "audio/ogg",
            "m4a" => "audio/mp4",
            _ => "application/octet-stream"
        };
    }

    public async Task<string> UploadTrackCoverAsync(Guid trackId, Stream fileStream, string fileName, string contentType)
    {
        var track = await _context.Tracks.FindAsync(trackId);
        if (track == null)
            throw new DomainNotFoundException($"Track {trackId} not found");

        var oldCoverPath = track.CoverUrl;
        var coverPath = await _storageService.UploadFileAsync(fileStream, fileName, contentType, $"covers/{trackId}");
        track.CoverUrl = coverPath;
        await _deletionQueue.TryEnqueueCoverIfUnreferencedAsync(oldCoverPath, excludingTrackId: track.Id);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException ex)
        {
            await _deletionQueue.CompensateUploadAsync(_storageService, coverPath);
            throw new DomainConflictException("曲目状态已变更，请刷新后重试", ex);
        }
        catch
        {
            await _deletionQueue.CompensateUploadAsync(_storageService, coverPath);
            throw;
        }

        _logger.LogInformation("Uploaded cover for track {TrackId}: {Path}", trackId, coverPath);
        return coverPath;
    }

    internal async Task PersistExtractedCoverReferenceAsync(
        Track track,
        string coverPath)
    {
        var previousCoverPath = track.CoverUrl;
        track.CoverUrl = coverPath;
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException ex)
        {
            track.CoverUrl = previousCoverPath;
            await _deletionQueue.CompensateUploadAsync(_storageService, coverPath);
            throw new DomainConflictException("曲目状态已变更，请刷新后重试", ex);
        }
        catch
        {
            track.CoverUrl = previousCoverPath;
            await _deletionQueue.CompensateUploadAsync(_storageService, coverPath);
            throw;
        }
    }

    public async Task<string> UploadTrackLyricsAsync(Guid trackId, Stream fileStream, string fileName, string contentType)
    {
        var track = await _context.Tracks.FindAsync(trackId);
        if (track == null)
            throw new DomainNotFoundException($"Track {trackId} not found");

        var oldLyricsPath = track.LyricsUrl;
        var data = await SidecarLyrics.ReadAsync(fileStream)
            ?? throw new DomainValidationException("歌词无法解码、为空或超过 1 MB。");
        using var normalized = new MemoryStream(System.Text.Encoding.UTF8.GetBytes(data.Content), false);
        var lyricsPath = await _storageService.UploadFileAsync(normalized, fileName, "text/plain; charset=utf-8", $"lyrics/{trackId}");
        track.LyricsUrl = lyricsPath;
        track.LyricsSource = "manual";
        track.LyricsFormat = data.IsSynced ? "synced" : "plain";
        track.LyricsInstrumental = false;
        track.LyricsLastAttemptedAt = null;
        _deletionQueue.TryEnqueue(oldLyricsPath);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException ex)
        {
            await _deletionQueue.CompensateUploadAsync(_storageService, lyricsPath);
            throw new DomainConflictException("曲目状态已变更，请刷新后重试", ex);
        }
        catch
        {
            await _deletionQueue.CompensateUploadAsync(_storageService, lyricsPath);
            throw;
        }

        _logger.LogInformation("Uploaded lyrics for track {TrackId}: {Path}", trackId, lyricsPath);
        return lyricsPath;
    }

    public async Task<StoredObjectDescriptor?> GetLyricsObjectAsync(Guid trackId)
    {
        var track = await _context.Tracks
            .AsNoTracking()
            .FirstOrDefaultAsync(item => item.Id == trackId);
        if (track == null || string.IsNullOrEmpty(track.LyricsUrl))
            return null;

        return new StoredObjectDescriptor(track.LyricsUrl, "text/plain; charset=utf-8");
    }

    public async Task<List<TagDto>> GetTrackTagsAsync(Guid trackId)
    {
        return await _context.TrackTags
            .AsNoTracking()
            .Where(tt => tt.TrackId == trackId)
            .Select(tt => new TagDto(
                tt.Tag.Id,
                tt.Tag.Name,
                tt.Tag.Category,
                tt.Tag.CoverUrl,
                tt.Tag.TrackTags.Count,
                tt.Tag.CreatedAt
            ))
            .ToListAsync();
    }

    public async Task<bool> SetTrackTagsAsync(Guid trackId, List<Guid> tagIds)
    {
        ArgumentNullException.ThrowIfNull(tagIds);

        var track = await _context.Tracks.FindAsync(trackId);
        if (track == null) return false;

        // Remove existing tags
        var existingTags = await _context.TrackTags
            .Where(tt => tt.TrackId == trackId)
            .ToListAsync();
        _context.TrackTags.RemoveRange(existingTags);

        // Add new tags
        var distinctIds = tagIds.Distinct().ToList();
        if (distinctIds.Count > 0)
        {
            var validTagIds = await _context.Tags
                .AsNoTracking()
                .Where(t => distinctIds.Contains(t.Id))
                .Select(t => t.Id)
                .ToListAsync();

            foreach (var tagId in validTagIds)
            {
                _context.TrackTags.Add(new TrackTag
                {
                    TrackId = trackId,
                    TagId = tagId
                });
            }
        }

        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException ex)
        {
            throw new DomainConflictException("曲目状态已变更，请刷新后重试", ex);
        }
        return true;
    }
}
