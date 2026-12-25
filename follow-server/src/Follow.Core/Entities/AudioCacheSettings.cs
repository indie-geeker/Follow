namespace Follow.Core.Entities;

/// <summary>What administrators chose for the converted-audio cache. There is at most one row.</summary>
public class AudioCacheSettings : BaseEntity
{
    public static readonly Guid SingletonId = new("5d0f6a52-6f0e-4c7b-9a35-0c1d8f6e2b41");

    /// <summary>Null keeps the size limit of the deployment.</summary>
    public long? MaxCacheBytes { get; set; }
    public bool PrecacheFavorites { get; set; }
    /// <summary>Comma-separated quality profiles to convert to.</summary>
    public string PrecacheQualities { get; set; } = "medium";
}

/// <summary>A track an administrator wants to keep converted.</summary>
public class AudioPrecacheTrack : BaseEntity
{
    public Guid TrackId { get; set; }

    public Track Track { get; set; } = null!;
}
