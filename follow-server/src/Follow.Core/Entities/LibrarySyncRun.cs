namespace Follow.Core.Entities;

public enum LibrarySyncTrigger
{
    Startup = 0,
    Scheduled = 1,
    Manual = 2
}

public enum LibrarySyncStatus
{
    Queued = 0,
    Running = 1,
    Completed = 2,
    Failed = 3,
    Cancelled = 4
}

/// <summary>
/// Durable audit record for a direct-read music library synchronization run.
/// </summary>
public class LibrarySyncRun : BaseEntity
{
    public LibrarySyncTrigger Trigger { get; set; }
    public Guid? RequestedByUserId { get; set; }
    public bool FullRescan { get; set; }
    public LibrarySyncStatus Status { get; set; } = LibrarySyncStatus.Queued;
    public int ScannedFiles { get; set; }
    public int AddedTracks { get; set; }
    public int UpdatedTracks { get; set; }
    public int MovedTracks { get; set; }
    public int MarkedMissingTracks { get; set; }
    public int RestoredTracks { get; set; }
    public int IgnoredFiles { get; set; }
    public int FailedFiles { get; set; }
    public string? ErrorSummary { get; set; }
    public string? FailureDetailsJson { get; set; }
    /// <summary>Why files were skipped, grouped by reason with sample paths.</summary>
    public string? IgnoredDetailsJson { get; set; }
    /// <summary>How many tracks the circuit breaker kept from being marked missing.</summary>
    public int PendingMissingTracks { get; set; }
    public string? PendingMissingPathsJson { get; set; }
    public bool OverwriteMetadata { get; set; }
    public bool ForceMissing { get; set; }
    public bool MissingCircuitBreakerTripped { get; set; }
    public DateTime? StartedAt { get; set; }
    public DateTime? CompletedAt { get; set; }

    public User? RequestedByUser { get; set; }
}
