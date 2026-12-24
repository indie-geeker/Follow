using System.Text.RegularExpressions;
using Follow.Core.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

public sealed partial class DirectLibrarySyncService
{
    private const string VariousArtists = "群星";

    [GeneratedRegex(@"\s*(?:[/、;；,，&＆+×]|\b(?:feat|ft|featuring)\b\.?)\s*", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex CollaboratorSeparator();

    private sealed record AlbumTrackRow(
        Guid Id,
        string Path,
        Guid AlbumId,
        string AlbumTitle,
        Guid? AlbumArtistId,
        string? AlbumArtistName,
        Guid? ArtistId,
        string? ArtistName,
        bool Locked,
        bool? AlbumArtistTagged);

    /// <summary>
    /// Files without an album-artist tag are first indexed under their own performer, which splits
    /// one album per guest artist. This joins tracks of one folder and album title again. It looks at
    /// the whole library so an interrupted scan heals on the next one; settled albums cost no writes.
    /// </summary>
    private async Task RegroupUntaggedAlbumsAsync(CancellationToken cancellationToken)
    {
        var rows = await _context.Tracks
            .AsNoTracking()
            .Where(t => t.AudioStorageKind == AudioStorageKind.ExternalLibrary &&
                        t.MissingSince == null &&
                        t.ExternalRelativePath != null &&
                        t.Album != null)
            .Select(t => new AlbumTrackRow(
                t.Id,
                t.ExternalRelativePath!,
                t.Album!.Id,
                t.Album.Title,
                t.Album.ArtistId,
                t.Album.Artist != null ? t.Album.Artist.Name : null,
                t.ArtistId,
                t.Artist != null ? t.Artist.Name : null,
                t.MetadataLocked,
                t.AlbumArtistTagged))
            .ToListAsync(cancellationToken);

        foreach (var folder in rows.GroupBy(row => FolderOf(row.Path), StringComparer.Ordinal))
        {
            var albums = folder.GroupBy(row => row.AlbumTitle, StringComparer.OrdinalIgnoreCase).ToArray();
            // Only a folder holding a single album proves that unrelated artists belong together;
            // a flat folder may well contain two different "Greatest Hits".
            var isAlbumFolder = albums.Length == 1;
            foreach (var album in albums)
            {
                // Hand-edited tracks stay where the administrator put them.
                var candidates = album.Where(row => !row.Locked).ToArray();
                if (candidates.DistinctBy(row => row.AlbumId).Count() < 2) continue;
                var untagged = candidates.Where(row => row.AlbumArtistTagged == false).ToArray();
                var anchors = candidates.Except(untagged).DistinctBy(row => row.AlbumId).ToArray();
                if (untagged.Length == 0 || anchors.Length > 1) continue;

                if (anchors.Length == 1)
                {
                    var joining = untagged.Where(row => row.AlbumId != anchors[0].AlbumId &&
                        (isAlbumFolder || HaveSamePrimaryArtist(row.ArtistName, anchors[0].AlbumArtistName))).ToArray();
                    await MoveToAlbumAsync(joining, anchors[0].AlbumId, cancellationToken);
                    continue;
                }

                var sets = isAlbumFolder
                    ? [untagged]
                    : untagged.GroupBy(row => PrimaryArtist(row.ArtistName), StringComparer.OrdinalIgnoreCase)
                        .Where(set => set.Key.Length > 0)
                        .Select(set => set.ToArray())
                        .ToArray();
                foreach (var set in sets.Where(set => set.DistinctBy(row => row.AlbumId).Count() > 1))
                {
                    var targetId = await ChooseAlbumAsync(set, cancellationToken);
                    if (targetId is { } id)
                        await MoveToAlbumAsync(set.Where(row => row.AlbumId != id).ToArray(), id, cancellationToken);
                }
            }
        }
    }

    private async Task<Guid?> ChooseAlbumAsync(AlbumTrackRow[] set, CancellationToken cancellationToken)
    {
        // An album whose artist performs none of these tracks was already grouped here or renamed by
        // hand. Keeping it preserves its ID and any edits when one of its files changes.
        var settled = set
            .Where(row => row.AlbumArtistName != null &&
                          set.All(other => !string.Equals(other.ArtistName, row.AlbumArtistName, StringComparison.OrdinalIgnoreCase)))
            .GroupBy(row => row.AlbumId)
            .OrderByDescending(group => group.Count())
            .ThenBy(group => group.Key)
            .FirstOrDefault();
        if (settled != null) return settled.Key;

        var named = set.Where(row => row.ArtistName != null).ToArray();
        if (named.Length == 0) return null;
        var main = named.GroupBy(row => PrimaryArtist(row.ArtistName), StringComparer.OrdinalIgnoreCase)
            .MaxBy(group => group.Count())!;
        Artist? artist;
        if (main.Count() * 2 > named.Length)
        {
            // "周杰伦" over "周杰伦/费玉清": the shortest credited name is the artist on their own.
            var row = main.OrderBy(item => item.ArtistName!.Length)
                .ThenBy(item => item.ArtistName, StringComparer.Ordinal).First();
            var existing = set.FirstOrDefault(item => item.AlbumArtistId == row.ArtistId);
            if (existing != null) return existing.AlbumId;
            artist = await _context.Artists.SingleOrDefaultAsync(item => item.Id == row.ArtistId, cancellationToken);
        }
        else
        {
            artist = await GetOrCreateArtistAsync(VariousArtists, cancellationToken);
        }

        if (artist == null) return null;
        var album = await GetOrCreateAlbumAsync(set[0].AlbumTitle, artist, null, cancellationToken);
        await _context.SaveChangesAsync(cancellationToken);
        _context.ChangeTracker.Clear();
        return album?.Id;
    }

    private async Task MoveToAlbumAsync(AlbumTrackRow[] rows, Guid albumId, CancellationToken cancellationToken)
    {
        if (rows.Length == 0) return;
        var ids = rows.Select(row => row.Id).ToArray();
        var previousAlbumIds = rows.Select(row => row.AlbumId).Distinct().ToArray();
        try
        {
            var target = await _context.Albums.SingleAsync(album => album.Id == albumId, cancellationToken);
            if (target.CoverUrl == null || target.Year == null)
            {
                var previous = await _context.Albums.AsNoTracking()
                    .Where(album => previousAlbumIds.Contains(album.Id))
                    .OrderBy(album => album.CreatedAt)
                    .ToListAsync(cancellationToken);
                target.CoverUrl ??= previous.FirstOrDefault(album => album.CoverUrl != null)?.CoverUrl;
                target.Year ??= previous.FirstOrDefault(album => album.Year != null)?.Year;
            }

            var tracks = await _context.Tracks
                .Where(track => ids.Contains(track.Id) && !track.MetadataLocked)
                .ToListAsync(cancellationToken);
            foreach (var track in tracks)
            {
                track.AlbumId = albumId;
                track.UpdatedAt = DateTime.UtcNow;
            }
            await _context.SaveChangesAsync(cancellationToken);
            _releasedAlbumIds.UnionWith(previousAlbumIds);
        }
        catch (DbUpdateConcurrencyException ex)
        {
            // Someone edited one of these tracks meanwhile; the next scan looks at the folder again.
            _logger.LogInformation(ex, "Postponed regrouping of {Count} direct-library tracks", rows.Length);
        }
        finally
        {
            _context.ChangeTracker.Clear();
        }
    }

    private Task PruneReleasedCatalogAsync(CancellationToken cancellationToken) =>
        OrphanCatalogPruner.PruneAsync(
            _context, _deletionQueue, _logger, _releasedAlbumIds, _releasedArtistIds,
            keepDescribedArtists: true, cancellationToken);

    private static string FolderOf(string relativePath) =>
        relativePath.LastIndexOf('/') is var index and >= 0 ? relativePath[..index] : string.Empty;

    internal static string PrimaryArtist(string? name) => string.IsNullOrWhiteSpace(name)
        ? string.Empty
        : CollaboratorSeparator().Split(name.Trim(), 2)[0] is { Length: > 0 } first ? first : name.Trim();

    private static bool HaveSamePrimaryArtist(string? left, string? right) =>
        PrimaryArtist(left) is { Length: > 0 } primary &&
        string.Equals(primary, PrimaryArtist(right), StringComparison.OrdinalIgnoreCase);
}
