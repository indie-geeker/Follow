using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Playlist management service
/// </summary>
public class PlaylistService : IPlaylistService
{
    private readonly FollowDbContext _context;

    public PlaylistService(FollowDbContext context)
    {
        _context = context;
    }

    public async Task<List<PlaylistDto>> GetUserPlaylistsAsync(Guid userId)
    {
        return await _context.Playlists
            .AsNoTracking()
            .Where(p => p.UserId == userId || p.IsPublic)
            .OrderByDescending(p => p.CreatedAt)
            .ThenBy(p => p.Id)
            .Select(p => new PlaylistDto(
                p.Id,
                p.Name,
                p.Description,
                p.CoverUrl,
                p.IsPublic,
                p.PlaylistTracks.Count,
                p.CreatedAt,
                p.UserId,
                p.User.Username,
                p.UserId == userId,
                p.UserId == userId))
            .ToListAsync();
    }

    public async Task<PlaylistDetailDto?> GetPlaylistByIdAsync(Guid id, Guid userId)
    {
        var playlist = await _context.Playlists
            .AsNoTracking()
            .Where(p => p.Id == id && (p.UserId == userId || p.IsPublic))
            .Select(p => new
            {
                p.Id,
                p.Name,
                p.Description,
                p.CoverUrl,
                p.IsPublic,
                p.CreatedAt,
                p.UserId,
                OwnerName = p.User.Username
            })
            .FirstOrDefaultAsync();

        if (playlist == null) return null;

        var tracks = await _context.PlaylistTracks
            .AsNoTracking()
            .Where(pt => pt.PlaylistId == id)
            .OrderBy(pt => pt.Position)
            .ThenBy(pt => pt.CreatedAt)
            .ThenBy(pt => pt.Id)
            .Select(pt => new TrackDto(
                pt.Track.Id,
                pt.Track.Title,
                pt.Track.DurationSeconds,
                pt.Track.CoverUrl,
                pt.Track.LyricsUrl,
                pt.Track.BitRate,
                pt.Track.Format,
                pt.Track.Artist != null
                    ? new ArtistDto(pt.Track.Artist.Id, pt.Track.Artist.Name, pt.Track.Artist.CoverUrl, pt.Track.Artist.Bio)
                    : null,
                pt.Track.Album != null
                    ? new AlbumDto(pt.Track.Album.Id, pt.Track.Album.Title, pt.Track.Album.Year, pt.Track.Album.CoverUrl, null)
                    : null,
                pt.Track.CreatedAt, pt.Track.MissingSince,
                pt.Track.AudioStorageKind == Follow.Core.Entities.AudioStorageKind.ExternalLibrary,
                pt.Track.LyricsInstrumental, pt.Track.LyricsFormat,
                pt.Track.Codec, pt.Track.IsLossless, pt.Track.SampleRateHz, pt.Track.BitDepth, pt.Track.BitRateKbps,
                TrackAudioVersion.Create(pt.Track.ContentSha256, pt.Track.FilePath, pt.Track.FileSizeBytes, pt.Track.ExternalFileModifiedAt),
                pt.Track.TrackNumber, pt.Track.DiscNumber, pt.Track.MetadataLocked))
            .ToListAsync();

        return new PlaylistDetailDto(
            playlist.Id,
            playlist.Name,
            playlist.Description,
            playlist.CoverUrl,
            playlist.IsPublic,
            tracks,
            playlist.CreatedAt,
            playlist.UserId,
            playlist.OwnerName,
            playlist.UserId == userId,
            playlist.UserId == userId
        );
    }

    public async Task<PlaylistDto> CreatePlaylistAsync(Guid userId, CreatePlaylistRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Name))
            throw new DomainValidationException("歌单名称不能为空");

        var playlist = new Playlist
        {
            Name = request.Name.Trim(),
            Description = request.Description,
            IsPublic = request.IsPublic,
            UserId = userId
        };

        _context.Playlists.Add(playlist);
        await _context.SaveChangesAsync();

        var ownerName = await _context.Users
            .AsNoTracking()
            .Where(user => user.Id == userId)
            .Select(user => user.Username)
            .SingleAsync();
        return ToDto(playlist, userId, ownerName, trackCount: 0);
    }

    public async Task<PlaylistDto?> UpdatePlaylistAsync(Guid id, Guid userId, UpdatePlaylistRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Name))
            throw new DomainValidationException("歌单名称不能为空");

        var playlist = await _context.Playlists
            .FirstOrDefaultAsync(p => p.Id == id && p.UserId == userId);

        if (playlist == null) return null;

        playlist.Name = request.Name.Trim();
        playlist.Description = request.Description;
        playlist.IsPublic = request.IsPublic;

        await _context.SaveChangesAsync();

        var ownerName = await _context.Users
            .AsNoTracking()
            .Where(user => user.Id == userId)
            .Select(user => user.Username)
            .SingleAsync();
        var trackCount = await _context.PlaylistTracks
            .AsNoTracking()
            .CountAsync(pt => pt.PlaylistId == id);

        return ToDto(playlist, userId, ownerName, trackCount);
    }

    public async Task<bool> DeletePlaylistAsync(Guid id, Guid userId)
    {
        var playlist = await _context.Playlists
            .FirstOrDefaultAsync(p => p.Id == id && p.UserId == userId);

        if (playlist == null) return false;

        _context.Playlists.Remove(playlist);
        await _context.SaveChangesAsync();

        return true;
    }

    public async Task<bool> AddTrackToPlaylistAsync(Guid playlistId, Guid trackId, Guid userId)
    {
        var playlistExists = await _context.Playlists
            .AsNoTracking()
            .AnyAsync(p => p.Id == playlistId && p.UserId == userId);

        if (!playlistExists) return false;

        // Check if track exists
        var trackExists = await _context.Tracks.AsNoTracking().AnyAsync(t => t.Id == trackId);
        if (!trackExists) return false;

        // Check if track already in playlist
        var alreadyAdded = await _context.PlaylistTracks
            .AsNoTracking()
            .AnyAsync(pt => pt.PlaylistId == playlistId && pt.TrackId == trackId);
        if (alreadyAdded) return true;

        var currentMax = await _context.PlaylistTracks
            .AsNoTracking()
            .Where(pt => pt.PlaylistId == playlistId)
            .Select(pt => (int?)pt.Position)
            .MaxAsync();
        var nextPosition = currentMax.HasValue ? currentMax.Value + 1 : 0;

        var playlistTrack = new PlaylistTrack
        {
            PlaylistId = playlistId,
            TrackId = trackId,
            Position = nextPosition
        };

        _context.PlaylistTracks.Add(playlistTrack);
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

    public async Task<bool> RemoveTrackFromPlaylistAsync(Guid playlistId, Guid trackId, Guid userId)
    {
        var playlist = await _context.Playlists
            .FirstOrDefaultAsync(p => p.Id == playlistId && p.UserId == userId);

        if (playlist == null) return false;

        var playlistTrack = await _context.PlaylistTracks
            .FirstOrDefaultAsync(pt => pt.PlaylistId == playlistId && pt.TrackId == trackId);

        if (playlistTrack == null) return false;

        _context.PlaylistTracks.Remove(playlistTrack);
        await _context.SaveChangesAsync();

        return true;
    }

    public async Task<bool> ReorderTracksAsync(Guid playlistId, Guid userId, List<Guid> trackIds)
    {
        ArgumentNullException.ThrowIfNull(trackIds);
        var playlist = await _context.Playlists
            .Include(p => p.PlaylistTracks)
            .FirstOrDefaultAsync(p => p.Id == playlistId && p.UserId == userId);

        if (playlist == null) return false;

        var currentTrackIds = playlist.PlaylistTracks
            .Select(item => item.TrackId)
            .ToHashSet();
        if (trackIds.Count != playlist.PlaylistTracks.Count ||
            trackIds.Distinct().Count() != trackIds.Count ||
            !currentTrackIds.SetEquals(trackIds))
        {
            throw new DomainValidationException("trackIds 必须是歌单全部曲目的唯一完整排列");
        }

        var tracksById = playlist.PlaylistTracks.ToDictionary(pt => pt.TrackId);
        for (int i = 0; i < trackIds.Count; i++)
        {
            tracksById[trackIds[i]].Position = i;
        }

        await _context.SaveChangesAsync();
        return true;
    }

    private static PlaylistDto ToDto(
        Playlist playlist,
        Guid currentUserId,
        string ownerName,
        int trackCount)
    {
        var isOwner = playlist.UserId == currentUserId;
        return new PlaylistDto(
            playlist.Id,
            playlist.Name,
            playlist.Description,
            playlist.CoverUrl,
            playlist.IsPublic,
            trackCount,
            playlist.CreatedAt,
            playlist.UserId,
            ownerName,
            isOwner,
            isOwner);
    }
}
