using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Services;

public sealed class TrackMediaResolver : ITrackMediaResolver
{
    private readonly FollowDbContext _context;
    private readonly LibraryRuntimeSettings _librarySettings;

    public TrackMediaResolver(
        FollowDbContext context,
        LibraryRuntimeSettings librarySettings)
    {
        _context = context;
        _librarySettings = librarySettings;
    }

    public async Task<TrackAudioMedia?> ResolveAudioAsync(
        Guid trackId,
        CancellationToken cancellationToken = default)
    {
        var track = await _context.Tracks
            .AsNoTracking()
            .FirstOrDefaultAsync(item => item.Id == trackId, cancellationToken);
        if (track == null || track.MissingSince != null)
            return null;

        var contentType = ResolveAudioContentType(track.Format, track.FilePath);
        var facts = new TrackAudioFacts(
            track.Codec,
            track.Container,
            track.IsLossless,
            track.SampleRateHz,
            track.BitDepth,
            track.Channels,
            track.BitRateKbps ?? (track.BitRate > 0 ? track.BitRate : null),
            track.ExactDurationMilliseconds ?? (track.DurationSeconds > 0 ? track.DurationSeconds * 1000L : null),
            track.ContentSha256);

        var audioVersion = TrackAudioVersion.Create(
            track.ContentSha256, track.FilePath, track.FileSizeBytes, track.ExternalFileModifiedAt);
        if (track.AudioStorageKind == AudioStorageKind.ManagedObject)
        {
            return new TrackAudioMedia(
                track.Id,
                AudioStorageKind.ManagedObject,
                contentType,
                ManagedObjectPath: track.FilePath,
                FullFilePath: null,
                KnownLength: track.FileSizeBytes,
                ETag: null,
                Facts: facts,
                AudioVersion: audioVersion);
        }

        if (!_librarySettings.IsDirectMode ||
            string.IsNullOrWhiteSpace(_librarySettings.DirectRoot) ||
            string.IsNullOrWhiteSpace(track.ExternalRelativePath))
        {
            return null;
        }

        string fullPath;
        try
        {
            var resolved = MusicImportPathPolicy.Resolve(
                _librarySettings.DirectRoot,
                track.ExternalRelativePath,
                _librarySettings.MaximumRelativePathLength);
            EnsureNoReparsePoints(_librarySettings.DirectRoot, resolved.RelativePath);
            fullPath = resolved.FullPath;
        }
        catch
        {
            ThrowIfLibraryOffline();
            return null;
        }

        var fileInfo = new FileInfo(fullPath);
        if (!fileInfo.Exists || MusicImportPathPolicy.IsReparsePoint(fileInfo))
        {
            ThrowIfLibraryOffline();
            return null;
        }

        var modified = MusicImportScanner.NormalizeDatabaseTimestamp(fileInfo.LastWriteTimeUtc);
        if (fileInfo.Length != track.FileSizeBytes || modified != track.ExternalFileModifiedAt)
            audioVersion = TrackAudioVersion.Create(null, track.FilePath, fileInfo.Length, modified);

        var etag = $"{fileInfo.Length:x}-{fileInfo.LastWriteTimeUtc.Ticks:x}";
        return new TrackAudioMedia(
            track.Id,
            AudioStorageKind.ExternalLibrary,
            contentType,
            ManagedObjectPath: null,
            FullFilePath: fullPath,
            KnownLength: fileInfo.Length,
            ETag: etag,
            Facts: facts,
            AudioVersion: audioVersion);
    }

    /// <summary>
    /// Only called once a file could not be resolved, so normal playback never pays for the probe.
    /// The track is indexed as present, which makes an empty root an offline drive, not a deletion.
    /// </summary>
    private void ThrowIfLibraryOffline()
    {
        if (DirectLibrarySource.Probe(_librarySettings) != DirectLibrarySourceState.Available)
            throw new LibraryOfflineException();
    }

    internal static void EnsureNoReparsePoints(string root, string relativePath)
    {
        var current = new DirectoryInfo(Path.GetFullPath(root));
        if (!current.Exists || MusicImportPathPolicy.IsReparsePoint(current))
            throw new InvalidOperationException("直读音乐根目录不可用或为符号链接。");

        var segments = relativePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
        for (var i = 0; i < segments.Length - 1; i++)
        {
            current = new DirectoryInfo(Path.Combine(current.FullName, segments[i]));
            if (!current.Exists || MusicImportPathPolicy.IsReparsePoint(current))
                throw new InvalidOperationException("直读音乐目录不允许包含符号链接。");
        }
    }

    internal static string ResolveAudioContentType(string? format, string? filePath)
    {
        if (!string.IsNullOrWhiteSpace(format))
        {
            var normalized = format.Trim().TrimStart('.').ToLowerInvariant();
            if (AudioFilePolicy.TryGetCanonicalContentType($"file.{normalized}", out var byFormat))
                return byFormat;
        }

        if (!string.IsNullOrWhiteSpace(filePath) &&
            AudioFilePolicy.TryGetCanonicalContentType(filePath, out var byPath))
        {
            return byPath;
        }

        return "application/octet-stream";
    }
}
