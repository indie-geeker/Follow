using Follow.Core.Entities;
using Follow.Core.Models;
using Follow.Shared.DTOs;

namespace Follow.Core.Interfaces;

/// <summary>
/// Interface for track management service
/// </summary>
public interface ITrackService
{
    /// <summary>
    /// Get one page of tracks matching the given filters
    /// </summary>
    Task<(List<TrackDto> Tracks, int TotalCount)> GetTracksAsync(
        TrackQuery request,
        CancellationToken cancellationToken = default);

    /// <summary>
    /// Get multiple tracks by IDs (bounded batch lookup)
    /// </summary>
    Task<List<TrackDto>> GetTracksByIdsAsync(
        IReadOnlyCollection<Guid> ids,
        CancellationToken cancellationToken = default);

    /// <summary>
    /// Unlock manual metadata override lock on a direct-library track
    /// </summary>
    Task<bool> UnlockTrackMetadataAsync(
        Guid id,
        CancellationToken cancellationToken = default);

    /// <summary>
    /// Permanently remove all missing direct-library track index records
    /// </summary>
    Task<MissingTrackPurgeResultDto> PurgeMissingDirectTracksAsync(
        CancellationToken cancellationToken = default);

    /// <summary>
    /// Get a track by ID
    /// </summary>
    Task<TrackDto?> GetTrackByIdAsync(Guid id);

    /// <summary>
    /// Update track metadata
    /// </summary>
    Task<TrackDto?> UpdateTrackAsync(Guid id, UpdateTrackRequest request);

    /// <summary>
    /// Delete a track
    /// </summary>
    Task<bool> DeleteTrackAsync(Guid id);

    /// <summary>
    /// Get storage descriptor for audio playback
    /// </summary>
    Task<StoredObjectDescriptor?> GetTrackObjectAsync(Guid id);

    /// <summary>
    /// Upload cover image for a track
    /// </summary>
    Task<string> UploadTrackCoverAsync(Guid trackId, Stream fileStream, string fileName, string contentType);

    /// <summary>
    /// Upload lyrics file for a track
    /// </summary>
    Task<string> UploadTrackLyricsAsync(Guid trackId, Stream fileStream, string fileName, string contentType);

    /// <summary>
    /// Get storage descriptor for track lyrics
    /// </summary>
    Task<StoredObjectDescriptor?> GetLyricsObjectAsync(Guid trackId);

    /// <summary>
    /// Get all tags for a track
    /// </summary>
    Task<List<TagDto>> GetTrackTagsAsync(Guid trackId);

    /// <summary>
    /// Set tags for a track (replaces existing tags)
    /// </summary>
    Task<bool> SetTrackTagsAsync(Guid trackId, List<Guid> tagIds);
}

public record UpdateTrackRequest(string? Title, Guid? ArtistId, Guid? AlbumId);
public sealed record StoredObjectDescriptor(string Path, string ContentType);
