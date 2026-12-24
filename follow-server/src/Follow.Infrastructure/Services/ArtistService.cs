using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Artist management service
/// </summary>
public class ArtistService : IArtistService
{
    private readonly FollowDbContext _context;
    private readonly IStorageService _storageService;
    private readonly StorageDeletionQueue _deletionQueue;
    private readonly ILogger<ArtistService> _logger;

    public ArtistService(
        FollowDbContext context,
        IStorageService storageService,
        StorageDeletionQueue deletionQueue,
        ILogger<ArtistService> logger)
    {
        _context = context;
        _storageService = storageService;
        _deletionQueue = deletionQueue;
        _logger = logger;
    }

    public async Task<List<ArtistDto>> GetArtistsAsync()
    {
        return await _context.Artists
            .AsNoTracking()
            .OrderBy(a => NameCollation.ByPinyin(a.Name))
            .ThenBy(a => a.Id)
            .Select(a => new ArtistDto(
                a.Id,
                a.Name,
                a.CoverUrl,
                a.Bio,
                a.Tracks.Count(t => t.MissingSince == null) +
                a.Albums.SelectMany(album => album.Tracks)
                    .Count(t => t.MissingSince == null && t.ArtistId != a.Id)))
            .ToListAsync();
    }

    public async Task<ArtistDto?> GetArtistByIdAsync(Guid id)
    {
        return await _context.Artists
            .AsNoTracking()
            .Where(item => item.Id == id)
            .Select(a => new ArtistDto(
                a.Id,
                a.Name,
                a.CoverUrl,
                a.Bio,
                a.Tracks.Count(t => t.MissingSince == null) +
                a.Albums.SelectMany(album => album.Tracks)
                    .Count(t => t.MissingSince == null && t.ArtistId != a.Id)))
            .FirstOrDefaultAsync();
    }

    public async Task<ArtistDto> CreateArtistAsync(CreateArtistRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Name))
            throw new DomainValidationException("歌手名称不能为空");

        var artist = new Artist
        {
            Name = request.Name.Trim(),
            Bio = request.Bio
        };

        _context.Artists.Add(artist);
        await _context.SaveChangesAsync();

        return new ArtistDto(artist.Id, artist.Name, artist.CoverUrl, artist.Bio);
    }

    public async Task<ArtistDto?> UpdateArtistAsync(Guid id, UpdateArtistRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Name))
            throw new DomainValidationException("歌手名称不能为空");

        var artist = await _context.Artists.FindAsync(id);
        if (artist == null) return null;

        artist.Name = request.Name.Trim();
        artist.Bio = request.Bio;
        
        await _context.SaveChangesAsync();

        return new ArtistDto(artist.Id, artist.Name, artist.CoverUrl, artist.Bio);
    }

    public async Task<bool> DeleteArtistAsync(Guid id)
    {
        var artist = await _context.Artists.FindAsync(id);
        if (artist == null) return false;

        _deletionQueue.TryEnqueue(artist.CoverUrl);
        _context.Artists.Remove(artist);
        await _context.SaveChangesAsync();

        return true;
    }

    public async Task<Artist?> GetOrCreateArtistByNameAsync(string name)
    {
        var artist = await _context.Artists.FirstOrDefaultAsync(a => a.Name == name);
        if (artist != null) return artist;

        artist = new Artist { Name = name };
        _context.Artists.Add(artist);

        return artist;
    }

    public async Task<string> UploadArtistCoverAsync(Guid id, Stream fileStream, string fileName, string contentType)
    {
        var artist = await _context.Artists.FindAsync(id);
        if (artist == null)
            throw new DomainNotFoundException($"Artist {id} not found");

        var oldCoverPath = artist.CoverUrl;
        var coverPath = await _storageService.UploadFileAsync(fileStream, fileName, contentType, $"artists/{id}/cover");
        artist.CoverUrl = coverPath;
        _deletionQueue.TryEnqueue(oldCoverPath);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch
        {
            await _deletionQueue.CompensateUploadAsync(_storageService, coverPath);
            throw;
        }

        _logger.LogInformation("Uploaded cover for artist {ArtistId}: {Path}", id, coverPath);
        return coverPath;
    }
}
