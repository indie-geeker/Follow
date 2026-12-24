namespace Follow.Shared.DTOs;

public sealed record SystemCapabilitiesDto(
    string LibraryMode,
    string StorageProvider,
    bool CanUpload,
    bool CanDirectSync,
    string? DirectLibraryAlias = null,
    bool LrcLibEnabled = false,
    TranscodingCapabilitiesDto? Transcoding = null,
    bool CanScanImport = false,
    bool TrackFilters = false);

public sealed record TranscodingCapabilitiesDto(bool Enabled, bool Available, IReadOnlyList<string> Profiles);
