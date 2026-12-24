using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Album management service
/// </summary>
public class AlbumService : IAlbumService
{
    private readonly FollowDbContext _context;
    private readonly IStorageService _storageService;
    private readonly StorageDeletionQueue _deletionQueue;
    private readonly ILogger<AlbumService> _logger;

    public AlbumService(
        FollowDbContext context,
        IStorageService storageService,
        StorageDeletionQueue deletionQueue,
        ILogger<AlbumService> logger)
    {
        _context = context;
        _storageService = storageService;
        _deletionQueue = deletionQueue;
        _logger = logger;
    }

    public async Task<List<AlbumDto>> GetAlbumsAsync()
    {
        return await _context.Albums
            .AsNoTracking()
            .OrderBy(a => NameCollation.ByPinyin(a.Title))
            .ThenBy(a => a.Id)
            .Select(a => new AlbumDto(
                a.Id,
                a.Title,
                a.Year,
                a.CoverUrl ?? a.Tracks
                    .Where(t => t.MissingSince == null && t.CoverUrl != null)
                    .OrderBy(t => t.DiscNumber ?? int.MaxValue)
                    .ThenBy(t => t.TrackNumber ?? int.MaxValue)
                    .ThenBy(t => t.CreatedAt)
                    .Select(t => t.CoverUrl)
                    .FirstOrDefault(),
                a.Artist != null ? new ArtistDto(a.Artist.Id, a.Artist.Name, a.Artist.CoverUrl, a.Artist.Bio) : null,
                a.Tracks.Count(t => t.MissingSince == null)))
            .ToListAsync();
    }

    public async Task<AlbumDto?> GetAlbumByIdAsync(Guid id)
    {
        return await _context.Albums
            .AsNoTracking()
            .Where(a => a.Id == id)
            .Select(a => new AlbumDto(
                a.Id,
                a.Title,
                a.Year,
                a.CoverUrl ?? a.Tracks
                    .Where(t => t.MissingSince == null && t.CoverUrl != null)
                    .OrderBy(t => t.DiscNumber ?? int.MaxValue)
                    .ThenBy(t => t.TrackNumber ?? int.MaxValue)
                    .ThenBy(t => t.CreatedAt)
                    .Select(t => t.CoverUrl)
                    .FirstOrDefault(),
                a.Artist != null ? new ArtistDto(a.Artist.Id, a.Artist.Name, a.Artist.CoverUrl, a.Artist.Bio) : null,
                a.Tracks.Count(t => t.MissingSince == null)))
            .FirstOrDefaultAsync();
    }

    public async Task<AlbumDto> CreateAlbumAsync(CreateAlbumRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Title))
            throw new DomainValidationException("专辑名称不能为空");

        if (request.ArtistId.HasValue &&
            !await _context.Artists.AsNoTracking().AnyAsync(a => a.Id == request.ArtistId.Value))
            throw new DomainValidationException("指定的艺术家不存在");

        var album = new Album
        {
            Title = request.Title.Trim(),
            Year = request.Year,
            ArtistId = request.ArtistId
        };

        _context.Albums.Add(album);
        await _context.SaveChangesAsync();

        if (request.ArtistId.HasValue)
        {
            await _context.Entry(album).Reference(a => a.Artist).LoadAsync();
        }

        return new AlbumDto(
            album.Id, 
            album.Title, 
            album.Year, 
            album.CoverUrl,
            album.Artist != null ? new ArtistDto(album.Artist.Id, album.Artist.Name, album.Artist.CoverUrl, album.Artist.Bio) : null
        );
    }

    public async Task<AlbumDto?> UpdateAlbumAsync(Guid id, UpdateAlbumRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Title))
            throw new DomainValidationException("专辑名称不能为空");

        var album = await _context.Albums.FindAsync(id);
        if (album == null) return null;

        if (request.ArtistId.HasValue &&
            !await _context.Artists.AsNoTracking().AnyAsync(a => a.Id == request.ArtistId.Value))
            throw new DomainValidationException("指定的艺术家不存在");

        album.Title = request.Title.Trim();
        album.Year = request.Year;
        album.ArtistId = request.ArtistId;

        await _context.SaveChangesAsync();
        await _context.Entry(album).Reference(a => a.Artist).LoadAsync();

        return new AlbumDto(
            album.Id, 
            album.Title, 
            album.Year, 
            album.CoverUrl,
            album.Artist != null ? new ArtistDto(album.Artist.Id, album.Artist.Name, album.Artist.CoverUrl, album.Artist.Bio) : null
        );
    }

    public async Task<bool> DeleteAlbumAsync(Guid id)
    {
        var album = await _context.Albums.FindAsync(id);
        if (album == null) return false;

        await _deletionQueue.TryEnqueueCoverIfUnreferencedAsync(album.CoverUrl, excludingAlbumId: album.Id);
        _context.Albums.Remove(album);
        await _context.SaveChangesAsync();

        return true;
    }

    public async Task<Album?> GetOrCreateAlbumAsync(string title, Guid? artistId)
    {
        var album = await _context.Albums.FirstOrDefaultAsync(a => a.Title == title && a.ArtistId == artistId);
        if (album != null) return album;

        album = new Album { Title = title, ArtistId = artistId };
        _context.Albums.Add(album);

        return album;
    }

    public async Task<string> UploadAlbumCoverAsync(Guid id, Stream fileStream, string fileName, string contentType)
    {
        var album = await _context.Albums.FindAsync(id);
        if (album == null)
            throw new DomainNotFoundException($"Album {id} not found");

        var oldCoverPath = album.CoverUrl;
        var coverPath = await _storageService.UploadFileAsync(fileStream, fileName, contentType, $"albums/{id}/cover");
        album.CoverUrl = coverPath;
        await _deletionQueue.TryEnqueueCoverIfUnreferencedAsync(oldCoverPath, excludingAlbumId: album.Id);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch
        {
            await _deletionQueue.CompensateUploadAsync(_storageService, coverPath);
            throw;
        }

        _logger.LogInformation("Uploaded cover for album {AlbumId}: {Path}", id, coverPath);
        return coverPath;
    }
}
