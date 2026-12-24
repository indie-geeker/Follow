namespace Follow.Core.Entities;

public enum AudioStorageKind
{
    ManagedObject = 0,
    ExternalLibrary = 1
}

/// <summary>
/// Music track entity
/// </summary>
public class Track : BaseEntity
{
    public required string Title { get; set; }
    public int DurationSeconds { get; set; }
    public required string FilePath { get; set; }
    public AudioStorageKind AudioStorageKind { get; set; } = AudioStorageKind.ManagedObject;
    public string? ExternalRelativePath { get; set; }
    public DateTime? ExternalFileModifiedAt { get; set; }
    public DateTime? MissingSince { get; set; }
    public bool MetadataLocked { get; set; }
    public string? CoverUrl { get; set; }
    /// <summary>"manual", "embedded", "folder", or null when the origin was never recorded.</summary>
    public string? CoverSource { get; set; }
    /// <summary>Fingerprint of the folder artwork files last considered for this track.</summary>
    public string? FolderCoverSignature { get; set; }
    /// <summary>
    /// Whether the file names its album artist. False marks albums grouped by folder; null means the
    /// tags have not been read since this was introduced.
    /// </summary>
    public bool? AlbumArtistTagged { get; set; }
    public string? LyricsUrl { get; set; }
    public string? LyricsSource { get; set; }
    public string? LyricsFormat { get; set; }
    public DateTime? LyricsLastAttemptedAt { get; set; }
    public bool LyricsInstrumental { get; set; }
    public int BitRate { get; set; }
    public string? Format { get; set; }
    public byte[]? ContentSha256 { get; set; }
    public long? FileSizeBytes { get; set; }
    public string? OriginalFileName { get; set; }
    public string? Codec { get; set; }
    public string? Container { get; set; }
    public bool? IsLossless { get; set; }
    public int? SampleRateHz { get; set; }
    public int? BitDepth { get; set; }
    public int? Channels { get; set; }
    public int? BitRateKbps { get; set; }
    public long? ExactDurationMilliseconds { get; set; }
    public int? TrackNumber { get; set; }
    public int? DiscNumber { get; set; }
    public string? FingerprintVersion { get; set; }
    public int? FingerprintAlgorithm { get; set; }
    public byte[]? FingerprintPayload { get; set; }
    public int? FingerprintFrameCount { get; set; }
    public long? FingerprintDurationMilliseconds { get; set; }
    
    // Foreign keys
    public Guid? ArtistId { get; set; }
    public Guid? AlbumId { get; set; }

    // Navigation properties
    public Artist? Artist { get; set; }
    public Album? Album { get; set; }
    public ICollection<PlaylistTrack> PlaylistTracks { get; set; } = [];
    public ICollection<PlayHistory> PlayHistories { get; set; } = [];
    public ICollection<Favorite> Favorites { get; set; } = [];
    public ICollection<TrackTag> TrackTags { get; set; } = [];
    public ICollection<TrackAudioRevision> AudioRevisions { get; set; } = [];
}
