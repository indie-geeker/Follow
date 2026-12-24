using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Tag management service implementation
/// </summary>
public class TagService : ITagService
{
    private readonly FollowDbContext _context;

    public TagService(FollowDbContext context)
    {
        _context = context;
    }

    public async Task<List<TagDto>> GetTagsAsync(string? category = null)
    {
        var query = _context.Tags.AsNoTracking().AsQueryable();
        
        if (!string.IsNullOrEmpty(category))
        {
            query = query.Where(t => t.Category == category);
        }

        return await query
            .OrderBy(t => t.Category)
            .ThenBy(t => t.Name)
            .Select(t => new TagDto(
                t.Id,
                t.Name,
                t.Category,
                t.CoverUrl,
                t.TrackTags.Count(tt => tt.Track.MissingSince == null),
                t.CreatedAt
            ))
            .ToListAsync();
    }

    public async Task<TagDto?> GetTagByIdAsync(Guid id)
    {
        return await _context.Tags
            .AsNoTracking()
            .Where(t => t.Id == id)
            .Select(t => new TagDto(
                t.Id,
                t.Name,
                t.Category,
                t.CoverUrl,
                t.TrackTags.Count(tt => tt.Track.MissingSince == null),
                t.CreatedAt
            ))
            .FirstOrDefaultAsync();
    }

    public async Task<TagDto> CreateTagAsync(CreateTagRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Name))
            throw new DomainValidationException("标签名称不能为空");

        var normalizedName = request.Name.Trim();
        if (await _context.Tags.AnyAsync(t => t.Name == normalizedName))
            throw new DomainConflictException("标签名称已存在");

        var tag = new Tag
        {
            Name = normalizedName,
            Category = request.Category
        };

        _context.Tags.Add(tag);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException { SqlState: Npgsql.PostgresErrorCodes.UniqueViolation })
        {
            throw new DomainConflictException("标签名称已存在", ex);
        }

        return new TagDto(
            tag.Id,
            tag.Name,
            tag.Category,
            tag.CoverUrl,
            0,
            tag.CreatedAt
        );
    }

    public async Task<TagDto?> UpdateTagAsync(Guid id, UpdateTagRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Name))
            throw new DomainValidationException("标签名称不能为空");

        var tag = await _context.Tags.FindAsync(id);
        if (tag == null) return null;

        var normalizedName = request.Name.Trim();
        if (await _context.Tags.AnyAsync(t => t.Id != id && t.Name == normalizedName))
            throw new DomainConflictException("标签名称已存在");

        tag.Name = normalizedName;
        tag.Category = request.Category;

        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException { SqlState: Npgsql.PostgresErrorCodes.UniqueViolation })
        {
            throw new DomainConflictException("标签名称已存在", ex);
        }

        var trackCount = await _context.TrackTags.CountAsync(tt => tt.TagId == id && tt.Track.MissingSince == null);

        return new TagDto(
            tag.Id,
            tag.Name,
            tag.Category,
            tag.CoverUrl,
            trackCount,
            tag.CreatedAt
        );
    }

    public async Task<bool> DeleteTagAsync(Guid id)
    {
        var tag = await _context.Tags.FindAsync(id);
        if (tag == null) return false;

        _context.Tags.Remove(tag);
        await _context.SaveChangesAsync();
        return true;
    }

    public async Task<(List<TrackDto> Tracks, int TotalCount)> GetTracksByTagAsync(Guid tagId, int page = 1, int pageSize = 20)
    {
        var offset = PaginationPolicy.GetOffset(page, pageSize);
        var query = _context.TrackTags
            .AsNoTracking()
            .Where(tt => tt.TagId == tagId && tt.Track.MissingSince == null)
            .Select(tt => tt.Track)
            .Include(t => t.Artist)
            .Include(t => t.Album);

        var totalCount = await query.CountAsync();

        var tracks = await query
            .OrderByDescending(t => t.CreatedAt)
            .ThenBy(t => t.Id)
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
                t.Album != null ? new AlbumDto(
                    t.Album.Id, 
                    t.Album.Title, 
                    t.Album.Year, 
                    t.Album.CoverUrl,
                    t.Album.Artist != null ? new ArtistDto(t.Album.Artist.Id, t.Album.Artist.Name, t.Album.Artist.CoverUrl, t.Album.Artist.Bio) : null
                ) : null,
                t.CreatedAt, t.MissingSince,
                t.AudioStorageKind == Follow.Core.Entities.AudioStorageKind.ExternalLibrary,
                t.LyricsInstrumental, t.LyricsFormat,
                t.Codec, t.IsLossless, t.SampleRateHz, t.BitDepth, t.BitRateKbps,
                TrackAudioVersion.Create(t.ContentSha256, t.FilePath, t.FileSizeBytes, t.ExternalFileModifiedAt),
                t.TrackNumber, t.DiscNumber, t.MetadataLocked
            ))
            .ToListAsync();

        return (tracks, totalCount);
    }
}
