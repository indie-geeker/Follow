namespace Follow.Shared.DTOs;

public record TrackDto(
    Guid Id,
    string Title,
    int DurationSeconds,
    string? CoverUrl,
    string? LyricsUrl,
    int BitRate,
    string? Format,
    ArtistDto? Artist,
    AlbumDto? Album,
    DateTime CreatedAt,
    DateTime? MissingSince = null,
    bool ExternalLyrics = false,
    bool LyricsInstrumental = false,
    string? LyricsFormat = null,
    string? Codec = null,
    bool? IsLossless = null,
    int? SampleRateHz = null,
    int? BitDepth = null,
    int? BitRateKbps = null,
    string? AudioVersion = null,
    int? TrackNumber = null,
    int? DiscNumber = null,
    bool MetadataLocked = false
);

public record ArtistDto(
    Guid Id,
    string Name,
    string? CoverUrl,
    string? Bio,
    int TrackCount = 0
);

public record AlbumDto(
    Guid Id,
    string Title,
    int? Year,
    string? CoverUrl,
    ArtistDto? Artist,
    int TrackCount = 0
);

public record BatchTrackLookupRequest(List<Guid> Ids);

public record PrepareTracksRequest(List<Guid>? Ids, string? Quality);

public record CreateArtistRequest(string Name, string? Bio);
public record UpdateArtistRequest(string Name, string? Bio);

public record CreateAlbumRequest(string Title, int? Year, Guid? ArtistId);
public record UpdateAlbumRequest(string Title, int? Year, Guid? ArtistId);
