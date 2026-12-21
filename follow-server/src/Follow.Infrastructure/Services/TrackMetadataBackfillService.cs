using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;

namespace Follow.Infrastructure.Services;

public sealed class TrackMetadataBackfillGate
{
    public SemaphoreSlim Semaphore { get; } = new(1, 1);
}

public sealed class TrackMetadataBackfillService
{
    private readonly FollowDbContext _context;
    private readonly IStorageService _storage;
    private readonly IAudioMetadataExtractor _extractor;
    private readonly EmbeddedTrackAssetWriter _assetWriter;
    private readonly StorageDeletionQueue _deletionQueue;
    private readonly ILogger<TrackMetadataBackfillService> _logger;
    private readonly Func<string> _temporaryPathFactory;
    private readonly LibraryRuntimeSettings _librarySettings;
    private readonly TrackMetadataBackfillGate _gate;

    public TrackMetadataBackfillService(
        FollowDbContext context,
        IStorageService storage,
        IAudioMetadataExtractor extractor,
        EmbeddedTrackAssetWriter assetWriter,
        StorageDeletionQueue deletionQueue,
        ILogger<TrackMetadataBackfillService>? logger = null,
        Func<string>? temporaryPathFactory = null,
        LibraryRuntimeSettings? librarySettings = null,
        TrackMetadataBackfillGate? gate = null)
    {
        _context = context;
        _storage = storage;
        _extractor = extractor;
        _assetWriter = assetWriter;
        _deletionQueue = deletionQueue;
        _logger = logger ?? NullLogger<TrackMetadataBackfillService>.Instance;
        _temporaryPathFactory = temporaryPathFactory ?? (() => Path.Combine(
            Path.GetTempPath(),
            $"follow-metadata-backfill-{Guid.NewGuid():N}.tmp"));
        _librarySettings = librarySettings ?? new LibraryRuntimeSettings();
        _gate = gate ?? new TrackMetadataBackfillGate();
    }

    public async Task<TrackMetadataBackfillResponse> RunAsync(
        TrackMetadataBackfillRequest request,
        CancellationToken cancellationToken = default)
    {
        if (request.Limit is < 1 or > 100)
            throw new ArgumentOutOfRangeException(
                nameof(request.Limit),
                "Limit must be between 1 and 100.");

        if (!await _gate.Semaphore.WaitAsync(0, cancellationToken))
            throw new Follow.Core.Exceptions.DomainConflictException("元数据回填任务正在执行中，请稍后再试。");

        try
        {
            var query = _context.Tracks
                .AsNoTracking()
                .Where(track => track.MissingSince == null &&
                                (track.CoverUrl == null ||
                                 (track.LyricsUrl == null &&
                                  !track.LyricsInstrumental &&
                                  track.LyricsSource != "manual")));
            if (request.AfterId.HasValue)
            {
                var afterId = request.AfterId.Value;
                query = query.Where(track => track.Id.CompareTo(afterId) > 0);
            }

            var candidates = await query
                .OrderBy(track => track.Id)
                .Take(request.Limit)
                .ToListAsync(cancellationToken);
            var entries = new List<TrackMetadataBackfillEntryDto>(candidates.Count);

            foreach (var track in candidates)
            {
                cancellationToken.ThrowIfCancellationRequested();
                entries.Add(await ProcessTrackAsync(track, request.DryRun, cancellationToken));
            }

            return new TrackMetadataBackfillResponse(
                request.DryRun,
                candidates.Count,
                entries.Count(entry => entry.CoverAvailable),
                entries.Count(entry => entry.LyricsAvailable),
                entries.Count(entry => entry.CoverUpdated || entry.LyricsUpdated),
                entries.Count(entry => entry.Status == "failed"),
                candidates.Count == 0 ? null : candidates[^1].Id,
                entries);
        }
        finally
        {
            _gate.Semaphore.Release();
        }
    }

    private async Task<TrackMetadataBackfillEntryDto> ProcessTrackAsync(
        Track track,
        bool dryRun,
        CancellationToken cancellationToken)
    {
        AudioMetadata metadata;
        var temporaryPath = _temporaryPathFactory();
        try
        {
            if (track.AudioStorageKind == AudioStorageKind.ExternalLibrary)
            {
                if (!_librarySettings.IsDirectMode ||
                    string.IsNullOrWhiteSpace(_librarySettings.DirectRoot) ||
                    string.IsNullOrWhiteSpace(track.ExternalRelativePath))
                {
                    return Failed(track.Id, "AUDIO_NOT_FOUND");
                }

                var resolved = MusicImportPathPolicy.Resolve(
                    _librarySettings.DirectRoot,
                    track.ExternalRelativePath,
                    _librarySettings.MaximumRelativePathLength);
                TrackMediaResolver.EnsureNoReparsePoints(_librarySettings.DirectRoot, resolved.RelativePath);
                var fileInfo = new FileInfo(resolved.FullPath);
                if (!fileInfo.Exists || MusicImportPathPolicy.IsReparsePoint(fileInfo))
                    return Failed(track.Id, "AUDIO_NOT_FOUND");

                await using var externalStream = new FileStream(
                    resolved.FullPath,
                    FileMode.Open,
                    FileAccess.Read,
                    FileShare.Read | FileShare.Delete,
                    64 * 1024,
                    FileOptions.Asynchronous | FileOptions.SequentialScan);
                metadata = await _extractor.ExtractAsync(
                    externalStream,
                    track.OriginalFileName ?? Path.GetFileName(resolved.FullPath),
                    cancellationToken);
            }
            else if (_storage is LocalFileStorageService localStorage)
            {
                var fullPath = localStorage.ResolveMediaPath(track.FilePath);
                var fileInfo = new FileInfo(fullPath);
                if (!fileInfo.Exists || MusicImportPathPolicy.IsReparsePoint(fileInfo))
                    return Failed(track.Id, "AUDIO_NOT_FOUND");

                await using var localStream = new FileStream(
                    fullPath,
                    FileMode.Open,
                    FileAccess.Read,
                    FileShare.Read | FileShare.Delete,
                    64 * 1024,
                    FileOptions.Asynchronous | FileOptions.SequentialScan);
                metadata = await _extractor.ExtractAsync(
                    localStream,
                    track.OriginalFileName ?? Path.GetFileName(fullPath),
                    cancellationToken);
            }
            else
            {
                var objectMetadata = await _storage.GetObjectMetadataAsync(
                    track.FilePath,
                    cancellationToken);
                if (objectMetadata == null)
                    return Failed(track.Id, "AUDIO_NOT_FOUND");

                await using var temporaryFile = new FileStream(
                    temporaryPath,
                    FileMode.CreateNew,
                    FileAccess.ReadWrite,
                    FileShare.None,
                    64 * 1024,
                    FileOptions.Asynchronous | FileOptions.SequentialScan);
                await _storage.CopyRangeToAsync(
                    track.FilePath,
                    0,
                    objectMetadata.Length,
                    temporaryFile,
                    cancellationToken);
                temporaryFile.Position = 0;
                metadata = await _extractor.ExtractAsync(
                    temporaryFile,
                    track.OriginalFileName ?? Path.GetFileName(track.FilePath),
                    cancellationToken);
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            _logger.LogWarning(exception, "Metadata backfill extraction failed for track {TrackId}", track.Id);
            return Failed(track.Id, "EXTRACTION_FAILED");
        }
        finally
        {
            if (File.Exists(temporaryPath)) File.Delete(temporaryPath);
        }

        var coverAvailable = track.CoverUrl == null &&
            EmbeddedTrackAssetWriter.IsSupportedCover(
                metadata.CoverData,
                metadata.CoverContentType);
        var timedLyrics = track.LyricsUrl == null &&
            !track.LyricsInstrumental &&
            !string.Equals(track.LyricsSource, "manual", StringComparison.Ordinal)
            ? EmbeddedLyricsPolicy.Normalize(metadata.TimedLyrics)
            : null;
        var lyricsAvailable = timedLyrics != null;

        if (dryRun || (!coverAvailable && !lyricsAvailable))
        {
            return new TrackMetadataBackfillEntryDto(
                track.Id,
                dryRun ? "dryRun" : "noSupportedAssets",
                coverAvailable,
                lyricsAvailable,
                false,
                false,
                null);
        }

        EmbeddedTrackAssetResult assets;
        try
        {
            assets = await _assetWriter.WriteAsync(
                track.Id,
                coverAvailable ? metadata.CoverData : null,
                coverAvailable ? metadata.CoverContentType : null,
                timedLyrics,
                cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            _logger.LogWarning(exception, "Metadata backfill asset write failed for track {TrackId}", track.Id);
            return Failed(
                track.Id,
                "ASSET_WRITE_FAILED",
                coverAvailable,
                lyricsAvailable);
        }

        try
        {
            var (coverUpdated, lyricsUpdated) = await PersistMissingReferencesAsync(
                track.Id,
                assets,
                cancellationToken);

            var unpersistedPaths = new List<string>(2);
            if (assets.CoverUrl != null && !coverUpdated)
                unpersistedPaths.Add(assets.CoverUrl);
            if (assets.LyricsUrl != null && !lyricsUpdated)
                unpersistedPaths.Add(assets.LyricsUrl);
            if (unpersistedPaths.Count > 0)
            {
                await CompensateAsync(unpersistedPaths);
            }

            return new TrackMetadataBackfillEntryDto(
                track.Id,
                coverUpdated || lyricsUpdated ? "updated" : "concurrentUpdateWon",
                coverAvailable,
                lyricsAvailable,
                coverUpdated,
                lyricsUpdated,
                null);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            _context.ChangeTracker.Clear();
            await CompensateAsync(assets.NewObjectPaths);
            throw;
        }
        catch (Exception exception)
        {
            _logger.LogWarning(exception, "Metadata backfill database write failed for track {TrackId}", track.Id);
            _context.ChangeTracker.Clear();
            await CompensateAsync(assets.NewObjectPaths);
            return Failed(
                track.Id,
                "DATABASE_WRITE_FAILED",
                coverAvailable,
                lyricsAvailable);
        }
    }

    private async Task<(bool CoverUpdated, bool LyricsUpdated)> PersistMissingReferencesAsync(
        Guid trackId,
        EmbeddedTrackAssetResult assets,
        CancellationToken cancellationToken)
    {
        if (_context.Database.IsRelational())
        {
            // Wrap both ExecuteUpdateAsync statements in one database transaction so a failure
            // in the second update rolls back the first and compensation can NEVER delete an
            // already-committed cover object referenced in PostgreSQL.
            await using var transaction = await _context.Database.BeginTransactionAsync(cancellationToken);
            var relationalCoverUpdated = false;
            var relationalLyricsUpdated = false;
            var now = DateTime.UtcNow;

            if (assets.CoverUrl != null)
            {
                var updatedCoverRows = await _context.Tracks
                    .Where(track => track.Id == trackId && track.CoverUrl == null)
                    .ExecuteUpdateAsync(setters => setters
                        .SetProperty(track => track.CoverUrl, assets.CoverUrl)
                        .SetProperty(track => track.UpdatedAt, now),
                        cancellationToken);
                relationalCoverUpdated = updatedCoverRows == 1;
                if (relationalCoverUpdated)
                {
                    await _context.Albums
                        .Where(album => album.CoverUrl == null &&
                                        album.Tracks.Any(t => t.Id == trackId))
                        .ExecuteUpdateAsync(setters => setters
                            .SetProperty(album => album.CoverUrl, assets.CoverUrl)
                            .SetProperty(album => album.UpdatedAt, now),
                            cancellationToken);
                }
            }

            if (assets.LyricsUrl != null)
            {
                var updatedLyricsRows = await _context.Tracks
                    .Where(track => track.Id == trackId &&
                                    track.LyricsUrl == null &&
                                    !track.LyricsInstrumental &&
                                    track.LyricsSource != "manual")
                    .ExecuteUpdateAsync(setters => setters
                        .SetProperty(track => track.LyricsUrl, assets.LyricsUrl)
                        .SetProperty(track => track.LyricsSource, "embedded")
                        .SetProperty(track => track.LyricsFormat, "synced")
                        .SetProperty(track => track.LyricsInstrumental, false)
                        .SetProperty(track => track.UpdatedAt, now),
                        cancellationToken);
                relationalLyricsUpdated = updatedLyricsRows == 1;
            }

            await transaction.CommitAsync(cancellationToken);
            return (relationalCoverUpdated, relationalLyricsUpdated);
        }

        _context.ChangeTracker.Clear();
        var current = await _context.Tracks
            .Include(track => track.Album)
            .SingleOrDefaultAsync(
                track => track.Id == trackId,
                cancellationToken);
        if (current == null) return (false, false);

        var coverUpdated = current.CoverUrl == null && assets.CoverUrl != null;
        var lyricsUpdated = current.LyricsUrl == null &&
            !current.LyricsInstrumental &&
            !string.Equals(current.LyricsSource, "manual", StringComparison.Ordinal) &&
            assets.LyricsUrl != null;
        if (coverUpdated)
        {
            current.CoverUrl = assets.CoverUrl;
            if (current.Album != null && current.Album.CoverUrl == null)
                current.Album.CoverUrl = assets.CoverUrl;
        }
        if (lyricsUpdated)
        {
            current.LyricsUrl = assets.LyricsUrl;
            current.LyricsSource = "embedded";
            current.LyricsFormat = "synced";
            current.LyricsInstrumental = false;
        }
        if (coverUpdated || lyricsUpdated)
        {
            current.UpdatedAt = DateTime.UtcNow;
            await _context.SaveChangesAsync(cancellationToken);
        }
        return (coverUpdated, lyricsUpdated);
    }

    private async Task CompensateAsync(IReadOnlyList<string> objectPaths)
    {
        foreach (var objectPath in objectPaths)
        {
            await _deletionQueue.CompensateUploadAsync(_storage, objectPath);
        }
    }

    private static TrackMetadataBackfillEntryDto Failed(
        Guid trackId,
        string errorCode,
        bool coverAvailable = false,
        bool lyricsAvailable = false) => new(
            trackId,
            "failed",
            coverAvailable,
            lyricsAvailable,
            false,
            false,
            errorCode);
}
