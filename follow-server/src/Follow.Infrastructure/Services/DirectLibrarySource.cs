using Follow.Core.Entities;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Services;

public enum DirectLibrarySourceState
{
    /// <summary>The root is absent, unreadable, or a symbolic link.</summary>
    Unavailable,

    /// <summary>
    /// The root is readable but holds nothing. A bind mount whose drive was ejected looks exactly
    /// like this, so callers must not read it as "every file was deleted".
    /// </summary>
    Empty,

    Available
}

/// <summary>Answers whether the direct-read library can be trusted right now.</summary>
public static class DirectLibrarySource
{
    public static DirectLibrarySourceState Probe(LibraryRuntimeSettings settings)
    {
        if (!settings.IsDirectMode || string.IsNullOrWhiteSpace(settings.DirectRoot))
            return DirectLibrarySourceState.Unavailable;

        try
        {
            var root = new DirectoryInfo(settings.DirectRoot);
            if (!root.Exists || MusicImportPathPolicy.IsReparsePoint(root))
                return DirectLibrarySourceState.Unavailable;
            // macOS leaves .DS_Store and similar entries behind, so they do not count as content.
            return root.EnumerateFileSystemInfos().Any(entry => !AudioFilePolicy.IsIgnoredSegment(entry.Name))
                ? DirectLibrarySourceState.Available
                : DirectLibrarySourceState.Empty;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            return DirectLibrarySourceState.Unavailable;
        }
    }

    /// <summary>
    /// An empty root is only plausible while no indexed track is expected to be there.
    /// </summary>
    public static async Task<bool> IsOnlineAsync(
        FollowDbContext context,
        LibraryRuntimeSettings settings,
        CancellationToken cancellationToken = default) =>
        Probe(settings) switch
        {
            DirectLibrarySourceState.Available => true,
            DirectLibrarySourceState.Empty => !await context.Tracks.AsNoTracking().AnyAsync(
                track => track.AudioStorageKind == AudioStorageKind.ExternalLibrary && track.MissingSince == null,
                cancellationToken),
            _ => false
        };
}

/// <summary>
/// Checks whether indexed files exist using the same rules as a scan: exact names from directory
/// listings, no symbolic links. Listings are cached, so use one instance per operation.
/// </summary>
internal sealed class DirectLibraryFileLookup(string root)
{
    private readonly Dictionary<string, Dictionary<string, bool>?> _listings = new(StringComparer.Ordinal);

    /// <returns>True or false when known; null when a directory on the way could not be read.</returns>
    public bool? Exists(string relativePath)
    {
        var directory = Path.GetFullPath(root);
        var segments = relativePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
        for (var index = 0; index < segments.Length; index++)
        {
            var listing = List(directory);
            if (listing == null) return null;
            var isFile = index == segments.Length - 1;
            if (!listing.TryGetValue(segments[index], out var isDirectory) || isDirectory == isFile)
                return false;
            directory = Path.Combine(directory, segments[index]);
        }
        return segments.Length > 0;
    }

    private Dictionary<string, bool>? List(string directory)
    {
        if (_listings.TryGetValue(directory, out var cached)) return cached;
        Dictionary<string, bool>? listing;
        try
        {
            listing = new DirectoryInfo(directory).EnumerateFileSystemInfos()
                .Where(entry => !MusicImportPathPolicy.IsReparsePoint(entry))
                .ToDictionary(entry => entry.Name, entry => entry is DirectoryInfo, StringComparer.Ordinal);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            listing = null;
        }
        return _listings[directory] = listing;
    }
}
