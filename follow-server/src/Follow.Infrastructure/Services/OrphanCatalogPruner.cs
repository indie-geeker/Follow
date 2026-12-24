using Follow.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Removes albums and artists that lost their last track. Only the given candidates are considered,
/// so entries an administrator created in advance are left alone.
/// </summary>
internal static class OrphanCatalogPruner
{
    /// <param name="keepDescribedArtists">Keep artists that have a bio or picture someone added by hand.</param>
    public static async Task PruneAsync(
        FollowDbContext context,
        StorageDeletionQueue deletionQueue,
        ILogger logger,
        HashSet<Guid> candidateAlbumIds,
        HashSet<Guid> candidateArtistIds,
        bool keepDescribedArtists = false,
        CancellationToken cancellationToken = default)
    {
        if (candidateAlbumIds.Count > 0)
        {
            var orphanAlbums = await context.Albums
                .Where(album => candidateAlbumIds.Contains(album.Id) &&
                                !context.Tracks.Any(track => track.AlbumId == album.Id))
                .ToListAsync(cancellationToken);
            if (orphanAlbums.Count > 0)
            {
                var orphanAlbumIds = orphanAlbums.Select(a => a.Id).ToHashSet();
                var candidateCovers = new HashSet<string>(StringComparer.Ordinal);
                foreach (var album in orphanAlbums)
                {
                    if (album.ArtistId.HasValue) candidateArtistIds.Add(album.ArtistId.Value);
                    if (!string.IsNullOrWhiteSpace(album.CoverUrl)) candidateCovers.Add(album.CoverUrl);
                    context.Albums.Remove(album);
                }

                foreach (var coverUrl in candidateCovers)
                {
                    await deletionQueue.TryEnqueueCoverIfUnreferencedAsync(
                        coverUrl,
                        excludingTrackIds: null,
                        excludingAlbumIds: orphanAlbumIds,
                        cancellationToken: cancellationToken);
                }

                try
                {
                    await context.SaveChangesAsync(cancellationToken);
                    context.ChangeTracker.Clear();
                }
                catch (DbUpdateConcurrencyException ex)
                {
                    logger.LogWarning(ex, "Skipping concurrent orphan album prune");
                    context.ChangeTracker.Clear();
                }
            }
        }

        if (candidateArtistIds.Count > 0)
        {
            var orphanArtists = await context.Artists
                .Where(artist => candidateArtistIds.Contains(artist.Id) &&
                                 (!keepDescribedArtists || (artist.Bio == null && artist.CoverUrl == null)) &&
                                 !context.Tracks.Any(track => track.ArtistId == artist.Id) &&
                                 !context.Albums.Any(album => album.ArtistId == artist.Id))
                .ToListAsync(cancellationToken);
            if (orphanArtists.Count > 0)
            {
                var orphanArtistIds = orphanArtists.Select(a => a.Id).ToHashSet();
                var candidateCovers = new HashSet<string>(StringComparer.Ordinal);
                foreach (var artist in orphanArtists)
                {
                    if (!string.IsNullOrWhiteSpace(artist.CoverUrl)) candidateCovers.Add(artist.CoverUrl);
                    context.Artists.Remove(artist);
                }

                foreach (var coverUrl in candidateCovers)
                {
                    var stillReferencedByArtist = await context.Artists
                        .AsNoTracking()
                        .AnyAsync(a => !orphanArtistIds.Contains(a.Id) && a.CoverUrl == coverUrl, cancellationToken);
                    if (!stillReferencedByArtist)
                    {
                        await deletionQueue.TryEnqueueCoverIfUnreferencedAsync(
                            coverUrl,
                            excludingTrackIds: null,
                            excludingAlbumId: null,
                            cancellationToken: cancellationToken);
                    }
                }

                try
                {
                    await context.SaveChangesAsync(cancellationToken);
                    context.ChangeTracker.Clear();
                }
                catch (DbUpdateConcurrencyException ex)
                {
                    logger.LogWarning(ex, "Skipping concurrent orphan artist prune");
                    context.ChangeTracker.Clear();
                }
            }
        }
    }
}
