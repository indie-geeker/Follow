using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace Follow.Infrastructure.Services;

/// <summary>
/// User music features: favorites and play history
/// </summary>
public class UserMusicService : IUserMusicService
{
    private readonly FollowDbContext _context;

    public UserMusicService(FollowDbContext context)
    {
        _context = context;
    }

    public async Task<List<TrackDto>> GetFavoritesAsync(Guid userId)
    {
        return await _context.Favorites
            .AsNoTracking()
            .Where(f => f.UserId == userId)
            .OrderByDescending(f => f.CreatedAt)
            .ThenBy(f => f.Id)
            .Select(f => new TrackDto(
                f.Track.Id,
                f.Track.Title,
                f.Track.DurationSeconds,
                f.Track.CoverUrl,
                f.Track.LyricsUrl,
                f.Track.BitRate,
                f.Track.Format,
                f.Track.Artist != null
                    ? new ArtistDto(f.Track.Artist.Id, f.Track.Artist.Name, f.Track.Artist.CoverUrl, f.Track.Artist.Bio)
                    : null,
                f.Track.Album != null
                    ? new AlbumDto(f.Track.Album.Id, f.Track.Album.Title, f.Track.Album.Year, f.Track.Album.CoverUrl, null)
                    : null,
                f.Track.CreatedAt, f.Track.MissingSince,
                f.Track.AudioStorageKind == Follow.Core.Entities.AudioStorageKind.ExternalLibrary,
                f.Track.LyricsInstrumental, f.Track.LyricsFormat,
                f.Track.Codec, f.Track.IsLossless, f.Track.SampleRateHz, f.Track.BitDepth, f.Track.BitRateKbps,
                TrackAudioVersion.Create(f.Track.ContentSha256, f.Track.FilePath, f.Track.FileSizeBytes, f.Track.ExternalFileModifiedAt),
                f.Track.TrackNumber, f.Track.DiscNumber, f.Track.MetadataLocked))
            .ToListAsync();
    }

    public async Task<bool> AddToFavoritesAsync(Guid userId, Guid trackId)
    {
        if (await _context.Favorites.AnyAsync(f => f.UserId == userId && f.TrackId == trackId))
            return true;

        var trackExists = await _context.Tracks.AnyAsync(t => t.Id == trackId);
        if (!trackExists) return false;

        var favorite = new Favorite
        {
            UserId = userId,
            TrackId = trackId
        };

        _context.Favorites.Add(favorite);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException { SqlState: Npgsql.PostgresErrorCodes.UniqueViolation })
        {
            return true;
        }

        return true;
    }

    public async Task<bool> RemoveFromFavoritesAsync(Guid userId, Guid trackId)
    {
        var favorite = await _context.Favorites
            .FirstOrDefaultAsync(f => f.UserId == userId && f.TrackId == trackId);

        if (favorite == null) return false;

        _context.Favorites.Remove(favorite);
        await _context.SaveChangesAsync();

        return true;
    }

    public async Task<bool> IsFavoriteAsync(Guid userId, Guid trackId)
    {
        return await _context.Favorites
            .AnyAsync(f => f.UserId == userId && f.TrackId == trackId);
    }

    public async Task<List<PlayHistoryItemDto>> GetPlayHistoryAsync(Guid userId, int limit = 50)
    {
        PaginationPolicy.ValidateLimit(limit);
        return await _context.PlayHistories
            .AsNoTracking()
            .Where(h => h.UserId == userId)
            .OrderByDescending(h => h.PlayedAt)
            .ThenBy(h => h.Id)
            .Take(limit)
            .Select(h => new PlayHistoryItemDto(
                new TrackDto(
                    h.Track.Id,
                    h.Track.Title,
                    h.Track.DurationSeconds,
                    h.Track.CoverUrl,
                    h.Track.LyricsUrl,
                    h.Track.BitRate,
                    h.Track.Format,
                    h.Track.Artist != null
                        ? new ArtistDto(h.Track.Artist.Id, h.Track.Artist.Name, h.Track.Artist.CoverUrl, h.Track.Artist.Bio)
                        : null,
                    h.Track.Album != null
                        ? new AlbumDto(h.Track.Album.Id, h.Track.Album.Title, h.Track.Album.Year, h.Track.Album.CoverUrl, null)
                        : null,
                    h.Track.CreatedAt, h.Track.MissingSince,
                h.Track.AudioStorageKind == Follow.Core.Entities.AudioStorageKind.ExternalLibrary,
                h.Track.LyricsInstrumental, h.Track.LyricsFormat,
                h.Track.Codec, h.Track.IsLossless, h.Track.SampleRateHz, h.Track.BitDepth, h.Track.BitRateKbps,
                TrackAudioVersion.Create(h.Track.ContentSha256, h.Track.FilePath, h.Track.FileSizeBytes, h.Track.ExternalFileModifiedAt),
                h.Track.TrackNumber, h.Track.DiscNumber, h.Track.MetadataLocked),
                h.PlayedAt,
                h.PlayDurationSeconds))
            .ToListAsync();
    }

    public async Task AddToPlayHistoryAsync(Guid userId, Guid trackId, int playDurationSeconds)
    {
        if (playDurationSeconds < 0)
            throw new DomainValidationException("播放时长不能为负数", nameof(playDurationSeconds));

        var trackExists = await _context.Tracks.AsNoTracking().AnyAsync(t => t.Id == trackId);
        if (!trackExists)
            throw new DomainNotFoundException($"Track {trackId} not found");

        // 1. Check if record already exists (Upsert logic, resilient to concurrent inserts)
        var now = DateTime.UtcNow;
        var existingRecord = await _context.PlayHistories
            .FirstOrDefaultAsync(h => h.UserId == userId && h.TrackId == trackId);

        if (existingRecord != null)
        {
            existingRecord.PlayedAt = now;
            existingRecord.PlayDurationSeconds = playDurationSeconds;
            await _context.SaveChangesAsync();
        }
        else
        {
            var history = new PlayHistory
            {
                UserId = userId,
                TrackId = trackId,
                PlayedAt = now,
                PlayDurationSeconds = playDurationSeconds
            };
            _context.PlayHistories.Add(history);
            try
            {
                await _context.SaveChangesAsync();
            }
            catch (DbUpdateException ex) when (ex.InnerException is PostgresException { SqlState: PostgresErrorCodes.UniqueViolation })
            {
                _context.ChangeTracker.Clear();
                var concurrent = await _context.PlayHistories
                    .FirstOrDefaultAsync(h => h.UserId == userId && h.TrackId == trackId);
                if (concurrent != null)
                {
                    concurrent.PlayedAt = now;
                    concurrent.PlayDurationSeconds = playDurationSeconds;
                    await _context.SaveChangesAsync();
                }
            }
        }

        // 3. Enforce Limit (300)
        // Get count
        var count = await _context.PlayHistories.CountAsync(h => h.UserId == userId);
        
        if (count > 300)
        {
            var oldestIds = await _context.PlayHistories
                .AsNoTracking()
                .Where(h => h.UserId == userId)
                .OrderByDescending(h => h.PlayedAt)
                .ThenBy(h => h.Id)
                .Skip(300)
                .Select(h => h.Id)
                .ToListAsync();

            if (oldestIds.Count > 0)
            {
                if (_context.Database.IsRelational())
                {
                    await _context.PlayHistories
                        .Where(h => oldestIds.Contains(h.Id))
                        .ExecuteDeleteAsync();
                }
                else
                {
                    var recordsToDelete = await _context.PlayHistories
                        .Where(h => oldestIds.Contains(h.Id))
                        .ToListAsync();
                    if (recordsToDelete.Count > 0)
                    {
                        _context.PlayHistories.RemoveRange(recordsToDelete);
                        await _context.SaveChangesAsync();
                    }
                }
            }
        }
    }

    public async Task<bool> RemoveFromPlayHistoryAsync(Guid userId, Guid trackId)
    {
        var historyItem = await _context.PlayHistories
            .FirstOrDefaultAsync(h => h.UserId == userId && h.TrackId == trackId);

        if (historyItem == null) return false;

        _context.PlayHistories.Remove(historyItem);
        await _context.SaveChangesAsync();

        return true;
    }
}
