using Follow.Core.Exceptions;

namespace Follow.Core.Models;

/// <summary>
/// Paging, filters and order for a track list. Different filters must all match.
/// </summary>
public sealed record TrackQuery
{
    public const int MaximumTagIds = 50;

    public int Page { get; init; } = 1;
    public int PageSize { get; init; } = 20;
    public string? Search { get; init; }
    public Guid? ArtistId { get; init; }
    public Guid? AlbumId { get; init; }
    public bool IncludeMissing { get; init; }
    public bool OnlyMissing { get; init; }

    /// <summary>Only tracks this user has favorited. Must come from the caller's own identity.</summary>
    public Guid? FavoritedByUserId { get; init; }

    /// <summary>Only tracks known to be lossless; tracks of unknown quality are left out.</summary>
    public bool LosslessOnly { get; init; }

    /// <summary>Only tracks carrying at least one of these tags.</summary>
    public IReadOnlyCollection<Guid> TagIds { get; init; } = [];

    /// <summary>Null keeps the default: disc order within an album, otherwise newest first.</summary>
    public TrackSort? Sort { get; init; }

    public static TrackSort? ParseSort(string? value) => value?.Trim().ToLowerInvariant() switch
    {
        null or "" => null,
        "recent" => TrackSort.Recent,
        "title" => TrackSort.Title,
        "artist" => TrackSort.Artist,
        _ => throw new DomainValidationException("sort 仅支持 recent、title 或 artist", "sort")
    };
}

public enum TrackSort
{
    Recent,
    Title,
    Artist
}
