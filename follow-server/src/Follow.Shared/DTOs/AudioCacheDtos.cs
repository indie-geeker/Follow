namespace Follow.Shared.DTOs;

/// <param name="StorageMode">"minio", "local", or "direct": where the original audio is read from.</param>
/// <param name="FreeDiskBytes">Free space on the cache's disk, or null when it cannot be read.</param>
/// <param name="PrecacheBudgetBytes">How much of the cache pre-cached tracks may take up.</param>
public sealed record AudioCacheStatusDto(
    bool TranscodingEnabled,
    bool TranscodingAvailable,
    string StorageMode,
    long UsedBytes,
    int FileCount,
    long? FreeDiskBytes,
    long MaxCacheBytes,
    long DefaultMaxCacheBytes,
    bool UsesDefaultMaxCacheBytes,
    long MinCacheBytes,
    long PrecacheBudgetBytes,
    AudioPrecacheStatusDto Precache);

/// <param name="State">"idle", "checking", "converting", "library-offline", "storage-unavailable", or "disk-full".</param>
/// <param name="NeededBytes">Measured or estimated size of everything that should be cached.</param>
/// <param name="Counts">Number of tracks per state; see <see cref="AudioPrecacheTrackDto"/>.</param>
public sealed record AudioPrecacheStatusDto(
    bool Favorites,
    IReadOnlyList<string> Qualities,
    string State,
    int ListedTracks,
    int FavoriteTracks,
    int TotalTracks,
    long NeededBytes,
    IReadOnlyDictionary<string, int> Counts);

public sealed record UpdateAudioCacheSettingsRequest(
    long? MaxCacheBytes, bool PrecacheFavorites, List<string>? PrecacheQualities);

/// <param name="State">"pending", "converting", "cached", "not-needed", "missing", "no-space", or "failed".</param>
public sealed record AudioPrecacheTrackDto(
    Guid TrackId, string Title, string? Artist, string? Album,
    bool Listed, int FavoriteCount, string State, long Bytes, string? Error);

public sealed record AudioPrecacheTracksDto(
    IReadOnlyList<AudioPrecacheTrackDto> Tracks, int TotalCount, int Page, int PageSize);

public sealed record AddAudioPrecacheTracksRequest(List<Guid>? Ids);

public sealed record AddAudioPrecacheTracksResponse(int Added, int AlreadyListed);

/// <param name="FileName">Decides how the text is read; pasted text has none.</param>
public sealed record MatchTrackListRequest(string? Text, string? FileName);

public sealed record MatchTrackListResponse(IReadOnlyList<TrackListLineDto> Lines);

/// <param name="State">"matched", "ambiguous", or "unmatched".</param>
/// <param name="Candidates">Every track to add when matched; the choices when ambiguous.</param>
public sealed record TrackListLineDto(
    int Line, string Text, string State, IReadOnlyList<TrackListCandidateDto> Candidates);

public sealed record TrackListCandidateDto(Guid Id, string Title, string? Artist, string? Album);
