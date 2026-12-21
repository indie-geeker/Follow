namespace Follow.Shared.DTOs;

public sealed record TriggerLibrarySyncRequest(
    bool FullRescan = false,
    bool OverwriteMetadata = false,
    bool ConfirmMissing = false);

public sealed record LibrarySyncFileFailureDto(string RelativePath, string Reason);

public sealed record LibrarySyncRunDto(
    Guid Id,
    string Trigger,
    bool FullRescan,
    string Status,
    int ScannedFiles,
    int AddedTracks,
    int UpdatedTracks,
    int MovedTracks,
    int MarkedMissingTracks,
    int RestoredTracks,
    int IgnoredFiles,
    int FailedFiles,
    string? ErrorSummary,
    DateTime CreatedAt,
    DateTime? StartedAt,
    DateTime? CompletedAt,
    IReadOnlyList<LibrarySyncFileFailureDto>? FileFailures = null,
    bool OverwriteMetadata = false,
    bool ForceMissing = false,
    bool MissingCircuitBreakerTripped = false);

public sealed record LibrarySyncStatusDto(
    bool Enabled,
    string SourceAlias,
    bool SourceAvailable,
    bool IsRunning,
    int ScanIntervalMinutes,
    int TotalDirectTracks,
    int MissingTracks,
    LibrarySyncRunDto? LatestRun);

public sealed record LibrarySyncRunPageDto(
    IReadOnlyList<LibrarySyncRunDto> Runs,
    int TotalCount,
    int Page,
    int PageSize,
    int TotalPages);
