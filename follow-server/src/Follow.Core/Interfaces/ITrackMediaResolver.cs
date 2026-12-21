using Follow.Core.Entities;

namespace Follow.Core.Interfaces;

public interface ITrackMediaResolver
{
    Task<TrackAudioMedia?> ResolveAudioAsync(
        Guid trackId,
        CancellationToken cancellationToken = default);
}

public sealed record TrackAudioFacts(
    string? Codec,
    string? Container,
    bool? IsLossless,
    int? SampleRateHz,
    int? BitDepth,
    int? Channels,
    int? BitRateKbps,
    long? ExactDurationMilliseconds,
    byte[]? ContentSha256);

public sealed record TrackAudioMedia(
    Guid TrackId,
    AudioStorageKind StorageKind,
    string ContentType,
    string? ManagedObjectPath,
    string? FullFilePath,
    long? KnownLength,
    string? ETag,
    TrackAudioFacts Facts,
    string? AudioVersion = null);
