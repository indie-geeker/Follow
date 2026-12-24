using System.Security.Cryptography;
using System.Text.Json;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;

namespace Follow.Infrastructure.Services;

public sealed class DirectLibrarySyncGate
{
    public SemaphoreSlim Gate { get; } = new(1, 1);
    public bool IsRunning => Gate.CurrentCount == 0;
}

/// <summary>
/// Navidrome-style incremental directory synchronization service.
/// Reads audio files directly from a read-only mounted library root without copying audio bytes.
/// </summary>
public sealed partial class DirectLibrarySyncService
{
    private const int MaximumPendingMissingPaths = 50;
    private const string ManualCover = "manual";
    private const string EmbeddedCover = "embedded";
    private const string FolderCover = "folder";
    private const int MaximumFailureDetails = 200;
    private const int CommitBatchSize = 50;
    private const int MaxConcurrencyRetries = 3;

    private static readonly HashSet<string> IgnoredDirectoryNames = new(StringComparer.OrdinalIgnoreCase)
    {
        ".Spotlight-V100",
        ".Trashes",
        ".fseventsd",
        ".TemporaryItems",
        ".DocumentRevisions-V100",
        "@eaDir",
        "#recycle",
        "$RECYCLE.BIN",
        "System Volume Information",
        "__MACOSX",
        ".git"
    };

    private readonly FollowDbContext _context;
    private readonly LibraryRuntimeSettings _settings;
    private readonly IAudioMetadataExtractor _metadataExtractor;
    private readonly EmbeddedTrackAssetWriter _assetWriter;
    private readonly IStorageService _storage;
    private readonly StorageDeletionQueue _deletionQueue;
    private readonly DirectLibrarySyncGate _syncGate;
    private readonly ILogger<DirectLibrarySyncService> _logger;

    // Per-run state. The gate allows one run at a time and each run gets its own scope.
    private Dictionary<string, string> _folderCoverSignatures = new(StringComparer.Ordinal);
    private readonly HashSet<Guid> _releasedAlbumIds = [];
    private readonly HashSet<Guid> _releasedArtistIds = [];

    public DirectLibrarySyncService(
        FollowDbContext context,
        LibraryRuntimeSettings settings,
        IAudioMetadataExtractor metadataExtractor,
        EmbeddedTrackAssetWriter assetWriter,
        IStorageService storage,
        StorageDeletionQueue deletionQueue,
        DirectLibrarySyncGate syncGate,
        ILogger<DirectLibrarySyncService>? logger = null)
    {
        _context = context;
        _settings = settings;
        _metadataExtractor = metadataExtractor;
        _assetWriter = assetWriter;
        _storage = storage;
        _deletionQueue = deletionQueue;
        _syncGate = syncGate;
        _logger = logger ?? NullLogger<DirectLibrarySyncService>.Instance;
    }

    /// <summary>Whether the library is readable and not suspiciously empty.</summary>
    public Task<bool> IsSourceOnlineAsync(CancellationToken cancellationToken = default) =>
        DirectLibrarySource.IsOnlineAsync(_context, _settings, cancellationToken);

    public async Task<LibrarySyncStatusDto> GetStatusAsync(CancellationToken cancellationToken = default)
    {
        var totalDirect = await _context.Tracks
            .AsNoTracking()
            .CountAsync(t => t.AudioStorageKind == AudioStorageKind.ExternalLibrary, cancellationToken);
        var missingDirect = await _context.Tracks
            .AsNoTracking()
            .CountAsync(
                t => t.AudioStorageKind == AudioStorageKind.ExternalLibrary && t.MissingSince != null,
                cancellationToken);
        var latestRun = await _context.LibrarySyncRuns
            .AsNoTracking()
            .OrderByDescending(r => r.CreatedAt)
            .ThenByDescending(r => r.Id)
            .FirstOrDefaultAsync(cancellationToken);

        var sourceState = DirectLibrarySource.Probe(_settings) switch
        {
            DirectLibrarySourceState.Unavailable => "unavailable",
            DirectLibrarySourceState.Empty when totalDirect > missingDirect => "empty",
            _ => "available"
        };

        return new LibrarySyncStatusDto(
            Enabled: _settings.IsDirectMode,
            SourceAlias: _settings.DirectAlias,
            SourceAvailable: sourceState == "available",
            IsRunning: _syncGate.IsRunning,
            ScanIntervalMinutes: _settings.ScanIntervalMinutes,
            TotalDirectTracks: totalDirect,
            MissingTracks: missingDirect,
            LatestRun: latestRun == null ? null : MapRun(latestRun),
            SourceState: sourceState);
    }

    public async Task<LibrarySyncRunPageDto> GetRunsAsync(
        int page = 1,
        int pageSize = 20,
        CancellationToken cancellationToken = default)
    {
        var offset = PaginationPolicy.GetOffset(page, pageSize);
        var totalCount = await _context.LibrarySyncRuns
            .AsNoTracking()
            .CountAsync(cancellationToken);
        var runs = await _context.LibrarySyncRuns
            .AsNoTracking()
            .OrderByDescending(r => r.CreatedAt)
            .ThenByDescending(r => r.Id)
            .Skip(offset)
            .Take(pageSize)
            .ToListAsync(cancellationToken);

        return new LibrarySyncRunPageDto(
            runs.Select(MapRun).ToArray(),
            totalCount,
            page,
            pageSize,
            totalCount == 0 ? 0 : (int)Math.Ceiling(totalCount / (double)pageSize));
    }

    public async Task<LibrarySyncRunDto?> GetRunAsync(Guid id, CancellationToken cancellationToken)
    {
        var run = await _context.LibrarySyncRuns.AsNoTracking()
            .SingleOrDefaultAsync(row => row.Id == id, cancellationToken);
        return run == null ? null : MapRun(run);
    }

    public async Task<LibrarySyncRunDto> EnqueueAsync(
        LibrarySyncTrigger trigger, Guid? userId, TriggerLibrarySyncRequest request, CancellationToken token)
    {
        if (!_settings.IsDirectMode)
            throw new DomainConflictException("当前未启用直读音乐目录模式。");

        if (await _context.LibrarySyncRuns.AnyAsync(row => row.Status == LibrarySyncStatus.Queued, token))
            throw new DomainConflictException("已有曲库同步任务等待执行。");

        var manual = trigger == LibrarySyncTrigger.Manual;
        var run = new LibrarySyncRun
        {
            Trigger = trigger,
            RequestedByUserId = userId,
            FullRescan = request.FullRescan || (manual && request.OverwriteMetadata),
            OverwriteMetadata = manual && request.OverwriteMetadata,
            ForceMissing = manual && request.ConfirmMissing
        };
        _context.LibrarySyncRuns.Add(run);
        try
        {
            await _context.SaveChangesAsync(token);
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException
            { SqlState: Npgsql.PostgresErrorCodes.UniqueViolation, ConstraintName: "UX_LibrarySyncRuns_Queued" })
        {
            _context.Entry(run).State = EntityState.Detached;
            throw new DomainConflictException("已有曲库同步任务等待执行。");
        }
        return MapRun(run);
    }

    public async Task<bool> ProcessNextQueuedAsync(CancellationToken token)
    {
        var run = await _context.LibrarySyncRuns.AsNoTracking()
            .Where(row => row.Status == LibrarySyncStatus.Queued)
            .OrderBy(row => row.CreatedAt).ThenBy(row => row.Id)
            .FirstOrDefaultAsync(token);
        if (run == null) return false;
        await SyncAsync(run.Trigger, run.RequestedByUserId, run.FullRescan, token,
            run.OverwriteMetadata, run.ForceMissing, queuedRunId: run.Id);
        return true;
    }

    public async Task<int> RecoverInterruptedRunsAsync(CancellationToken cancellationToken = default)
    {
        var now = DateTime.UtcNow;
        if (_context.Database.IsRelational())
        {
            return await _context.LibrarySyncRuns
                .Where(run => run.Status == LibrarySyncStatus.Running)
                .ExecuteUpdateAsync(setters => setters
                    .SetProperty(run => run.Status, LibrarySyncStatus.Failed)
                    .SetProperty(run => run.ErrorSummary, "上次同步因服务重启或异常中断。")
                    .SetProperty(run => run.CompletedAt, now)
                    .SetProperty(run => run.UpdatedAt, now),
                    cancellationToken);
        }

        var stuckRuns = await _context.LibrarySyncRuns
            .Where(run => run.Status == LibrarySyncStatus.Running)
            .ToListAsync(cancellationToken);
        if (stuckRuns.Count == 0)
            return 0;

        foreach (var stuck in stuckRuns)
        {
            stuck.Status = LibrarySyncStatus.Failed;
            stuck.ErrorSummary = "上次同步因服务重启或异常中断。";
            stuck.CompletedAt = now;
            stuck.UpdatedAt = now;
        }

        await _context.SaveChangesAsync(cancellationToken);
        return stuckRuns.Count;
    }

    public async Task<LibrarySyncRunDto> SyncAsync(
        LibrarySyncTrigger trigger,
        Guid? requestedByUserId = null,
        bool fullRescan = false,
        CancellationToken cancellationToken = default,
        bool overwriteMetadata = false,
        bool confirmMissing = false,
        Guid? queuedRunId = null)
    {
        if (!_settings.IsDirectMode)
            throw new DomainConflictException("当前未启用直读音乐目录模式（Library:Mode=Direct）。");

        if (!await _syncGate.Gate.WaitAsync(0, cancellationToken))
            throw new DomainConflictException("已有曲库同步任务正在执行中，请稍后再试。");

        overwriteMetadata = trigger == LibrarySyncTrigger.Manual && overwriteMetadata;
        confirmMissing = trigger == LibrarySyncTrigger.Manual && confirmMissing;
        fullRescan |= overwriteMetadata;
        var newAssetPaths = new List<string>();
        var failures = new List<LibrarySyncFileFailureDto>();
        var unreadablePaths = new List<string>();
        var ignored = new IgnoredFileTally();
        _folderCoverSignatures = new(StringComparer.Ordinal);
        _releasedAlbumIds.Clear();
        _releasedArtistIds.Clear();
        var now = DateTime.UtcNow;
        var started = false;
        var run = new LibrarySyncRun
        {
            Trigger = trigger,
            RequestedByUserId = requestedByUserId,
            FullRescan = fullRescan,
            OverwriteMetadata = overwriteMetadata,
            ForceMissing = confirmMissing,
            Status = LibrarySyncStatus.Running,
            StartedAt = now
        };
        try
        {
            if (queuedRunId is Guid id)
            {
                run = await _context.LibrarySyncRuns.SingleAsync(row => row.Id == id, cancellationToken);
                if (run.Status != LibrarySyncStatus.Queued)
                    return MapRun(run);
                run.Status = LibrarySyncStatus.Running;
                run.StartedAt = now;
            }
            else
            {
                _context.LibrarySyncRuns.Add(run);
            }
            try
            {
                await _context.SaveChangesAsync(cancellationToken);
                started = true;
            }
            catch (DbUpdateConcurrencyException) when (queuedRunId.HasValue)
            {
                _context.ChangeTracker.Clear();
                return MapRun(await _context.LibrarySyncRuns.AsNoTracking()
                    .SingleAsync(row => row.Id == queuedRunId, cancellationToken));
            }
            if (DirectLibrarySource.Probe(_settings) == DirectLibrarySourceState.Unavailable)
            {
                throw new DirectoryNotFoundException(
                    "直读音乐目录不可用或为符号链接，请检查挂载路径。");
            }

            var rootPath = Path.TrimEndingDirectorySeparator(Path.GetFullPath(_settings.DirectRoot));
            var discovered = EnumerateAudioFiles(rootPath, RecordUnreadablePath, ignored, cancellationToken);
            run.ScannedFiles = discovered.Count;
            run.IgnoredFiles = ignored.Total;
            await FlushRunProgressAsync(run, cancellationToken);

            var existingTracks = await _context.Tracks
                .AsNoTracking()
                .Where(t => t.AudioStorageKind == AudioStorageKind.ExternalLibrary)
                .Select(t => new ExistingTrackSnapshot(
                    t.Id,
                    t.ExternalRelativePath,
                    t.FileSizeBytes,
                    t.ExternalFileModifiedAt,
                    t.MissingSince,
                    t.ContentSha256,
                    t.Title,
                    t.Artist != null ? t.Artist.Name : null,
                    t.DurationSeconds,
                    t.ExactDurationMilliseconds,
                    t.CoverSource,
                    t.FolderCoverSignature))
                .ToListAsync(cancellationToken);

            var activeExistingCount = existingTracks.Count(t => t.MissingSince == null);
            var discoveredByPath = discovered.ToDictionary(
                f => f.RelativePath,
                StringComparer.Ordinal);
            var existingByPath = new Dictionary<string, ExistingTrackSnapshot>(StringComparer.Ordinal);
            foreach (var track in existingTracks)
            {
                if (!string.IsNullOrWhiteSpace(track.ExternalRelativePath))
                    existingByPath[track.ExternalRelativePath] = track;
            }

            // Identify candidate tracks whose previous path disappeared this scan (eligible for move/rename matching)
            var disappearedCandidates = existingTracks
                .Where(t => !string.IsNullOrWhiteSpace(t.ExternalRelativePath) &&
                            !discoveredByPath.ContainsKey(t.ExternalRelativePath!) &&
                            !IsUnreadable(t.ExternalRelativePath!))
                .ToList();

            // An ejected drive leaves an empty mount behind, whatever the size of the library.
            var disappearedActive = disappearedCandidates.Where(t => t.MissingSince == null).ToList();
            if (!confirmMissing && discovered.Count == 0 && disappearedActive.Count > 0)
            {
                TripMissingCircuitBreaker(disappearedActive);
                throw new InvalidOperationException(
                    $"安全熔断：直读目录扫描到 0 个音频文件，但数据库已有 {activeExistingCount} 首有效曲目。已中止缺失标记以防挂载盘掉线误伤曲库。");
            }
            var reclaimedIds = new HashSet<Guid>();
            var coverUrlByHash = new Dictionary<string, string>(StringComparer.Ordinal);
            var folderCoverCache = new Dictionary<string, (byte[] Data, string ContentType)?>(StringComparer.Ordinal);
            var replacedCoverUrls = new HashSet<string>(StringComparer.Ordinal);
            var replacedLyricsUrls = new HashSet<string>(StringComparer.Ordinal);
            var batchFiles = new List<DiscoveredAudioFile>(CommitBatchSize);
            var batchReclaimedIds = new List<Guid>();
            var batchAdded = 0;
            var batchUpdated = 0;
            var batchMoved = 0;
            var batchRestored = 0;
            var pendingMutations = 0;

            async Task<bool> ProcessDiscoveredFileAsync(DiscoveredAudioFile file)
            {
                if (existingByPath.TryGetValue(file.RelativePath, out var existing))
                {
                    var audioUnchanged = !fullRescan &&
                        (!_settings.ComputeSha256OnScan || existing.ContentSha256 != null) &&
                        existing.FileSizeBytes == file.SizeBytes &&
                        existing.ExternalFileModifiedAt == file.ModifiedAtUtc;

                    // Artwork files sit next to the audio, so the audio's own size and time never reveal them.
                    var folderCoverStale = existing.CoverSource is not (ManualCover or EmbeddedCover) &&
                        !string.Equals(
                            existing.FolderCoverSignature,
                            FolderCoverSignature(file),
                            StringComparison.Ordinal);

                    if (audioUnchanged && !folderCoverStale)
                    {
                        if (existing.MissingSince != null)
                        {
                            var tracked = await LoadTrackedTrackAsync(existing.Id, cancellationToken);
                            if (tracked != null)
                            {
                                tracked.MissingSince = null;
                                tracked.UpdatedAt = DateTime.UtcNow;
                                batchRestored++;
                                return true;
                            }
                        }
                        return false;
                    }

                    var trackedExisting = await LoadTrackedTrackAsync(existing.Id, cancellationToken);
                    if (trackedExisting == null) return false;
                    var fileAssetPaths = new List<string>(2);
                    try
                    {
                        await UpdateExistingTrackFromFileAsync(
                            trackedExisting,
                            file,
                            fileAssetPaths,
                            coverUrlByHash,
                            folderCoverCache,
                            replacedCoverUrls,
                            replacedLyricsUrls,
                            overwriteMetadata,
                            coverOnly: audioUnchanged,
                            cancellationToken);
                        newAssetPaths.AddRange(fileAssetPaths);
                    }
                    catch
                    {
                        await DiscardAssetsAsync(fileAssetPaths);
                        throw;
                    }
                    if (trackedExisting.MissingSince != null)
                    {
                        trackedExisting.MissingSince = null;
                        batchRestored++;
                    }
                    batchUpdated++;
                    return true;
                }

                // New path: extract metadata and check if it is a moved/renamed disappeared track
                var (metadata, sha256) = await ReadFileFactsAsync(file, cancellationToken);
                var movedCandidate = FindMovedCandidate(
                    disappearedCandidates,
                    reclaimedIds,
                    file,
                    metadata,
                    sha256);

                if (movedCandidate != null)
                {
                    var movedTrack = await LoadTrackedTrackAsync(movedCandidate.Id, cancellationToken);
                    if (movedTrack == null) return false;
                    var wasMissing = movedTrack.MissingSince != null;
                    var fileAssetPaths = new List<string>(2);
                    try
                    {
                        await ApplyExistingTrackUpdateAsync(
                            movedTrack,
                            file,
                            metadata,
                            sha256,
                            fileAssetPaths,
                            coverUrlByHash,
                            folderCoverCache,
                            replacedCoverUrls,
                            replacedLyricsUrls,
                            overwriteMetadata,
                            coverOnly: false,
                            cancellationToken);
                        newAssetPaths.AddRange(fileAssetPaths);
                    }
                    catch
                    {
                        await DiscardAssetsAsync(fileAssetPaths);
                        throw;
                    }
                    movedTrack.ExternalRelativePath = file.RelativePath;
                    movedTrack.FilePath = BuildExternalTrackKey(file.RelativePath);
                    movedTrack.MissingSince = null;
                    reclaimedIds.Add(movedTrack.Id);
                    batchReclaimedIds.Add(movedTrack.Id);
                    batchMoved++;
                    if (wasMissing) batchRestored++;
                    return true;
                }

                var createdAssetPaths = new List<string>(2);
                try
                {
                    await CreateNewTrackFromFileAsync(file, metadata, sha256, createdAssetPaths, coverUrlByHash, folderCoverCache, cancellationToken);
                    newAssetPaths.AddRange(createdAssetPaths);
                }
                catch
                {
                    await DiscardAssetsAsync(createdAssetPaths);
                    throw;
                }
                batchAdded++;
                return true;
            }

            async Task DiscardAssetsAsync(List<string> paths)
            {
                // Later files must not reuse a cover that is about to be deleted.
                foreach (var stale in coverUrlByHash.Where(pair => paths.Contains(pair.Value)).ToArray())
                    coverUrlByHash.Remove(stale.Key);
                await CompensateUnreferencedAssetsAsync(paths);
            }

            async Task CommitPendingBatchAsync()
            {
                if (pendingMutations == 0) return;

                try
                {
                    await SaveBatchWithConcurrencyResolutionAsync(newAssetPaths, overwriteMetadata, cancellationToken);
                    run.AddedTracks += batchAdded;
                    run.UpdatedTracks += batchUpdated;
                    run.MovedTracks += batchMoved;
                    run.RestoredTracks += batchRestored;
                    _context.ChangeTracker.Clear();
                    await EnqueueReplacedAssetsAsync(replacedCoverUrls, replacedLyricsUrls, cancellationToken);
                    await FlushRunProgressAsync(run, cancellationToken);
                }
                catch (DbUpdateException batchEx) when (IsRowDataConstraintException(batchEx))
                {
                    _logger.LogWarning(
                        batchEx,
                        "Direct library sync batch commit failed for {BatchCount} file(s); retrying individually to isolate failing files",
                        batchFiles.Count);
                    _context.ChangeTracker.Clear();
                    await CompensateUnreferencedAssetsAsync(newAssetPaths);
                    newAssetPaths.Clear();
                    coverUrlByHash.Clear();
                    replacedCoverUrls.Clear();
                    replacedLyricsUrls.Clear();
                    foreach (var reclaimedId in batchReclaimedIds)
                        reclaimedIds.Remove(reclaimedId);

                    if (batchFiles.Count == 1)
                    {
                        RecordFileFailure(batchFiles[0], batchEx);
                        _logger.LogWarning(
                            batchEx,
                            "Failed to persist direct-library file {RelativePath}",
                            batchFiles[0].RelativePath);
                    }
                    else
                    {
                        foreach (var singleFile in batchFiles)
                        {
                            batchAdded = 0;
                            batchUpdated = 0;
                            batchMoved = 0;
                            batchRestored = 0;
                            batchReclaimedIds.Clear();
                            try
                            {
                                var mutated = await ProcessDiscoveredFileAsync(singleFile);
                                if (mutated)
                                {
                                    await SaveBatchWithConcurrencyResolutionAsync(newAssetPaths, overwriteMetadata, cancellationToken);
                                    run.AddedTracks += batchAdded;
                                    run.UpdatedTracks += batchUpdated;
                                    run.MovedTracks += batchMoved;
                                    run.RestoredTracks += batchRestored;
                                    _context.ChangeTracker.Clear();
                                    await EnqueueReplacedAssetsAsync(replacedCoverUrls, replacedLyricsUrls, cancellationToken);
                                }
                            }
                            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
                            {
                                throw;
                            }
                            catch (Exception singleEx)
                            {
                                _context.ChangeTracker.Clear();
                                await CompensateUnreferencedAssetsAsync(newAssetPaths);
                                newAssetPaths.Clear();
                                coverUrlByHash.Clear();
                                replacedCoverUrls.Clear();
                                replacedLyricsUrls.Clear();
                                foreach (var reclaimedId in batchReclaimedIds)
                                    reclaimedIds.Remove(reclaimedId);
                                RecordFileFailure(singleFile, singleEx);
                                _logger.LogWarning(
                                    singleEx,
                                    "Failed to persist direct-library file {RelativePath}",
                                    singleFile.RelativePath);
                            }
                        }
                    }

                    await FlushRunProgressAsync(run, cancellationToken);
                }
                finally
                {
                    batchFiles.Clear();
                    batchReclaimedIds.Clear();
                    batchAdded = 0;
                    batchUpdated = 0;
                    batchMoved = 0;
                    batchRestored = 0;
                    pendingMutations = 0;
                }
            }

            foreach (var file in discovered)
            {
                cancellationToken.ThrowIfCancellationRequested();

                try
                {
                    if (await ProcessDiscoveredFileAsync(file))
                    {
                        batchFiles.Add(file);
                        pendingMutations++;
                    }
                }
                catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
                {
                    throw;
                }
                catch (Exception ex)
                {
                    RecordFileFailure(file, ex);
                    _logger.LogWarning(
                        ex,
                        "Failed to process direct-library file {RelativePath}",
                        file.RelativePath);
                }

                if (pendingMutations >= CommitBatchSize)
                {
                    await CommitPendingBatchAsync();
                }
            }

            if (pendingMutations > 0)
            {
                await CommitPendingBatchAsync();
            }

            // Runs before the circuit breaker below, which must not leave committed files ungrouped.
            await RegroupUntaggedAlbumsAsync(cancellationToken);
            await PruneReleasedCatalogAsync(cancellationToken);

            var newlyMissingTracks = disappearedActive
                .Where(track => !reclaimedIds.Contains(track.Id))
                .ToList();
            var newlyMissingIds = newlyMissingTracks.Select(track => track.Id).ToArray();
            var newlyMissing = newlyMissingIds.Length;
            if (!confirmMissing && activeExistingCount >= _settings.MissingCircuitBreakerMinTracks &&
                newlyMissing * 100L >= (long)activeExistingCount * _settings.MissingCircuitBreakerPercent)
            {
                TripMissingCircuitBreaker(newlyMissingTracks);
                throw new InvalidOperationException(
                    $"安全熔断：{activeExistingCount} 首有效曲目中有 {newlyMissing} 首将标记为缺失。请检查挂载目录后重试。");
            }

            // Mark disappeared tracks that were not reclaimed by a move/rename as missing.
            var markTime = DateTime.UtcNow;
            foreach (var chunk in newlyMissingIds.Chunk(CommitBatchSize))
            {
                var missingBatch = await _context.Tracks
                    .Where(t => chunk.Contains(t.Id) && t.MissingSince == null)
                    .ToListAsync(cancellationToken);
                foreach (var missingTrack in missingBatch)
                {
                    missingTrack.MissingSince = markTime;
                    missingTrack.UpdatedAt = markTime;
                    run.MarkedMissingTracks++;
                }
                if (missingBatch.Count > 0)
                {
                    await SaveBatchWithConcurrencyResolutionAsync(newAssetPaths, overwriteMetadata, cancellationToken);
                    _context.ChangeTracker.Clear();
                }
            }

            var finalRun = await _context.LibrarySyncRuns.FindAsync([run.Id], cancellationToken) ?? run;
            SaveScanFacts(finalRun);
            finalRun.FailureDetailsJson = SerializeFailures();
            finalRun.Status = LibrarySyncStatus.Completed;
            if (unreadablePaths.Count != 0)
                finalRun.ErrorSummary = "部分文件或目录无法读取，已保留其中曲目的原状态。";
            finalRun.CompletedAt = DateTime.UtcNow;
            await SaveBatchWithConcurrencyResolutionAsync(newAssetPaths, overwriteMetadata, cancellationToken);
            run = finalRun;

            _logger.LogInformation(
                "Direct library sync {RunId} completed: scanned={Scanned}, added={Added}, updated={Updated}, moved={Moved}, restored={Restored}, missing={Missing}, failed={Failed}",
                run.Id,
                run.ScannedFiles,
                run.AddedTracks,
                run.UpdatedTracks,
                run.MovedTracks,
                run.RestoredTracks,
                run.MarkedMissingTracks,
                run.FailedFiles);

            return MapRun(run);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            _context.ChangeTracker.Clear();
            await CompensateUnreferencedAssetsAsync(newAssetPaths);
            if (!started) throw;
            var trackedRun = await _context.LibrarySyncRuns.FindAsync([run.Id], CancellationToken.None);
            if (trackedRun != null)
            {
                SaveScanFacts(trackedRun);
                trackedRun.Status = LibrarySyncStatus.Cancelled;
                trackedRun.ErrorSummary = "同步任务已取消。";
                trackedRun.CompletedAt = DateTime.UtcNow;
                await _context.SaveChangesAsync(CancellationToken.None);
            }
            throw;
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Direct library sync {RunId} failed", run.Id);
            _context.ChangeTracker.Clear();
            await CompensateUnreferencedAssetsAsync(newAssetPaths);
            if (!started) throw;
            var trackedRun = await _context.LibrarySyncRuns.FindAsync([run.Id], CancellationToken.None);
            if (trackedRun != null)
            {
                SaveScanFacts(trackedRun);
                trackedRun.Status = LibrarySyncStatus.Failed;
                trackedRun.ErrorSummary = Truncate(ex.Message, 2048);
                trackedRun.CompletedAt = DateTime.UtcNow;
                await _context.SaveChangesAsync(CancellationToken.None);
                return MapRun(trackedRun);
            }
            throw;
        }
        finally
        {
            _syncGate.Gate.Release();
        }

        string? SerializeFailures() =>
            failures.Count == 0 ? null : JsonSerializer.Serialize(failures);

        void SaveScanFacts(LibrarySyncRun target)
        {
            target.ScannedFiles = run.ScannedFiles;
            target.AddedTracks = run.AddedTracks;
            target.UpdatedTracks = run.UpdatedTracks;
            target.MovedTracks = run.MovedTracks;
            target.MarkedMissingTracks = run.MarkedMissingTracks;
            target.RestoredTracks = run.RestoredTracks;
            target.IgnoredFiles = run.IgnoredFiles;
            target.FailedFiles = run.FailedFiles;
            target.FailureDetailsJson = SerializeFailures();
            target.IgnoredDetailsJson = ignored.Serialize();
            target.MissingCircuitBreakerTripped = run.MissingCircuitBreakerTripped;
            target.PendingMissingTracks = run.PendingMissingTracks;
            target.PendingMissingPathsJson = run.PendingMissingPathsJson;
        }

        void TripMissingCircuitBreaker(List<ExistingTrackSnapshot> tracks)
        {
            run.MissingCircuitBreakerTripped = true;
            run.PendingMissingTracks = tracks.Count;
            run.PendingMissingPathsJson = JsonSerializer.Serialize(tracks
                .Select(track => track.ExternalRelativePath!)
                .Order(StringComparer.Ordinal)
                .Take(MaximumPendingMissingPaths));
        }

        bool IsUnreadable(string relativePath) => unreadablePaths.Any(path =>
            relativePath.StartsWith(path, StringComparison.Ordinal) &&
            (relativePath.Length == path.Length || relativePath[path.Length] == '/'));

        void RecordFileFailure(DiscoveredAudioFile file, Exception exception)
        {
            run.FailedFiles++;
            if (failures.Count >= MaximumFailureDetails) return;
            var reason = exception switch
            {
                FileNotFoundException or DirectoryNotFoundException => "扫描期间文件已移走或删除",
                UnauthorizedAccessException => "文件无读取权限",
                IOException => "文件读取或媒体资源保存失败",
                DbUpdateException => "曲目索引写入失败",
                _ => "无法解析文件标签或处理媒体资源"
            };
            failures.Add(new(file.RelativePath, reason));
        }

        void RecordUnreadablePath(string relativePath, Exception exception)
        {
            unreadablePaths.Add(relativePath);
            run.FailedFiles++;
            _logger.LogWarning(
                exception,
                "Skipped unreadable direct-library path {RelativePath}",
                relativePath);
            if (failures.Count >= MaximumFailureDetails) return;
            var reason = exception switch
            {
                UnauthorizedAccessException => "无读取权限",
                FileNotFoundException or DirectoryNotFoundException => "扫描期间已移走或删除",
                _ => "读取失败"
            };
            failures.Add(new(relativePath, reason));
        }
    }

    private async Task SaveBatchWithConcurrencyResolutionAsync(
        List<string> uncommittedAssetPaths,
        bool overwriteMetadata,
        CancellationToken cancellationToken)
    {
        var revertedAssetPaths = new List<string>();
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                await _context.SaveChangesAsync(cancellationToken);
                uncommittedAssetPaths.Clear();
                if (revertedAssetPaths.Count > 0)
                {
                    await CompensateUnreferencedAssetsAsync(revertedAssetPaths);
                }
                return;
            }
            catch (DbUpdateConcurrencyException ex) when (attempt < MaxConcurrencyRetries)
            {
                foreach (var entry in ex.Entries)
                {
                    if (entry.Entity is not Track track)
                        throw;

                    var dbValues = await entry.GetDatabaseValuesAsync(cancellationToken);
                    if (dbValues == null)
                    {
                        if (!string.IsNullOrWhiteSpace(track.CoverUrl) && uncommittedAssetPaths.Contains(track.CoverUrl))
                            revertedAssetPaths.Add(track.CoverUrl);
                        if (!string.IsNullOrWhiteSpace(track.LyricsUrl) && uncommittedAssetPaths.Contains(track.LyricsUrl))
                            revertedAssetPaths.Add(track.LyricsUrl);
                        entry.State = EntityState.Detached;
                        continue;
                    }

                    var dbMetadataLocked = dbValues.GetValue<bool>(nameof(Track.MetadataLocked));
                    entry.OriginalValues.SetValues(dbValues);

                    // An administrator may upload a cover while its file is being scanned.
                    var dbCoverSource = dbValues.GetValue<string?>(nameof(Track.CoverSource));
                    if (dbCoverSource == ManualCover && !overwriteMetadata)
                        KeepDatabaseCover();

                    if (dbMetadataLocked && !overwriteMetadata)
                    {
                        track.Title = dbValues.GetValue<string>(nameof(Track.Title));
                        track.ArtistId = dbValues.GetValue<Guid?>(nameof(Track.ArtistId));
                        track.AlbumId = dbValues.GetValue<Guid?>(nameof(Track.AlbumId));
                        track.Artist = null;
                        track.Album = null;
                        track.MetadataLocked = true;

                        KeepDatabaseCover();

                        var dbLyrics = dbValues.GetValue<string?>(nameof(Track.LyricsUrl));
                        var dbLyricsSource = dbValues.GetValue<string?>(nameof(Track.LyricsSource));
                        if (!string.IsNullOrWhiteSpace(dbLyrics) || string.Equals(dbLyricsSource, "manual", StringComparison.Ordinal))
                        {
                            if (!string.IsNullOrWhiteSpace(track.LyricsUrl) &&
                                !string.Equals(track.LyricsUrl, dbLyrics, StringComparison.Ordinal) &&
                                uncommittedAssetPaths.Contains(track.LyricsUrl))
                            {
                                revertedAssetPaths.Add(track.LyricsUrl);
                            }
                            track.LyricsUrl = dbLyrics;
                            track.LyricsSource = dbLyricsSource;
                            track.LyricsFormat = dbValues.GetValue<string?>(nameof(Track.LyricsFormat));
                            track.LyricsInstrumental = dbValues.GetValue<bool>(nameof(Track.LyricsInstrumental));
                        }
                    }
                    else if (overwriteMetadata)
                    {
                        track.MetadataLocked = false;
                    }

                    void KeepDatabaseCover()
                    {
                        var dbCover = dbValues.GetValue<string?>(nameof(Track.CoverUrl));
                        if (string.IsNullOrWhiteSpace(dbCover)) return;
                        if (!string.IsNullOrWhiteSpace(track.CoverUrl) &&
                            !string.Equals(track.CoverUrl, dbCover, StringComparison.Ordinal) &&
                            uncommittedAssetPaths.Contains(track.CoverUrl))
                        {
                            revertedAssetPaths.Add(track.CoverUrl);
                        }
                        track.CoverUrl = dbCover;
                        track.CoverSource = dbCoverSource;
                        track.FolderCoverSignature = dbValues.GetValue<string?>(nameof(Track.FolderCoverSignature));
                    }
                }
            }
        }
    }

    private async Task CompensateUnreferencedAssetsAsync(List<string> paths)
    {
        if (paths.Count == 0)
            return;

        var uniquePaths = paths.Distinct(StringComparer.Ordinal).ToArray();
        HashSet<string> referenced;
        try
        {
            var trackRefs = await _context.Tracks
                .AsNoTracking()
                .Where(track =>
                    (track.CoverUrl != null && uniquePaths.Contains(track.CoverUrl)) ||
                    (track.LyricsUrl != null && uniquePaths.Contains(track.LyricsUrl)))
                .Select(track => new { track.CoverUrl, track.LyricsUrl })
                .ToListAsync();
            var albumRefs = await _context.Albums
                .AsNoTracking()
                .Where(album => album.CoverUrl != null && uniquePaths.Contains(album.CoverUrl))
                .Select(album => album.CoverUrl!)
                .ToListAsync();

            referenced = new HashSet<string>(albumRefs, StringComparer.Ordinal);
            foreach (var item in trackRefs)
            {
                if (item.CoverUrl != null) referenced.Add(item.CoverUrl);
                if (item.LyricsUrl != null) referenced.Add(item.LyricsUrl);
            }
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "Could not query referenced direct-library assets for cleanup");
            return;
        }

        foreach (var path in uniquePaths)
        {
            if (referenced.Contains(path))
                continue;
            try
            {
                await _deletionQueue.CompensateUploadAsync(_storage, path);
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Could not compensate direct-library asset {ObjectPath} for cleanup", path);
            }
        }
    }

    internal static bool ShouldIgnoreDirectoryName(string name) =>
        string.IsNullOrEmpty(name) ||
        name.StartsWith('.') ||
        IgnoredDirectoryNames.Contains(name);

    internal static bool ShouldIgnoreFileName(string name) =>
        string.IsNullOrEmpty(name) ||
        name.StartsWith("._", StringComparison.Ordinal) ||
        name.StartsWith('.');

    private List<DiscoveredAudioFile> EnumerateAudioFiles(
        string rootPath,
        Action<string, Exception> onUnreadable,
        IgnoredFileTally ignored,
        CancellationToken cancellationToken)
    {
        var files = new List<DiscoveredAudioFile>();
        var folderCovers = new Dictionary<string, List<string>>(StringComparer.Ordinal);
        string RelativePathOf(FileSystemInfo entry) => Path.GetRelativePath(rootPath, entry.FullName)
            .Replace(Path.DirectorySeparatorChar, '/');
        var stack = new Stack<DirectoryInfo>();
        stack.Push(new DirectoryInfo(rootPath));

        while (stack.TryPop(out var directory))
        {
            cancellationToken.ThrowIfCancellationRequested();
            IEnumerable<FileSystemInfo> entries;
            try
            {
                entries = directory.EnumerateFileSystemInfos().ToArray();
            }
            catch (Exception ex) when (ex is UnauthorizedAccessException or DirectoryNotFoundException or IOException)
            {
                var relativeDir = RelativePathOf(directory);
                if (relativeDir == ".")
                    throw;
                onUnreadable(relativeDir, ex);
                continue;
            }

            foreach (var entry in entries)
            {
                cancellationToken.ThrowIfCancellationRequested();
                bool isReparsePoint;
                try
                {
                    isReparsePoint = MusicImportPathPolicy.IsReparsePoint(entry);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    // Could be a file or a whole folder; either way its tracks must not count as gone.
                    onUnreadable(RelativePathOf(entry), ex);
                    continue;
                }

                if (isReparsePoint)
                {
                    ignored.Add(IgnoredFileTally.SymbolicLink, RelativePathOf(entry));
                    continue;
                }

                if (entry is DirectoryInfo childDir)
                {
                    if (ShouldIgnoreDirectoryName(childDir.Name))
                    {
                        ignored.Add(IgnoredFileTally.Hidden, RelativePathOf(entry));
                        continue;
                    }
                    stack.Push(childDir);
                    continue;
                }

                if (entry is not FileInfo file)
                    continue;

                if (ShouldIgnoreFileName(file.Name))
                {
                    ignored.Add(IgnoredFileTally.Hidden, RelativePathOf(entry));
                    continue;
                }

                long fileLength;
                DateTime lastWriteTimeUtc;
                try
                {
                    fileLength = file.Length;
                    lastWriteTimeUtc = file.LastWriteTimeUtc;
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    onUnreadable(RelativePathOf(entry), ex);
                    continue;
                }

                var relativePath = RelativePathOf(entry);
                if (IsFolderCoverCandidate(file.Name, fileLength))
                {
                    if (!folderCovers.TryGetValue(directory.FullName, out var covers))
                        folderCovers[directory.FullName] = covers = [];
                    covers.Add($"{file.Name}|{fileLength}|{lastWriteTimeUtc.Ticks}");
                }
                try
                {
                    AudioFilePolicy.ValidateCandidate(
                        relativePath,
                        fileLength,
                        _settings.MaximumFileBytes,
                        _settings.MaximumRelativePathLength);
                }
                catch (Exception ex) when (ex is ArgumentException or DomainValidationException)
                {
                    ignored.Add(
                        IgnoredFileTally.Classify(file.Name, fileLength, _settings.MaximumFileBytes),
                        relativePath);
                    continue;
                }

                files.Add(new DiscoveredAudioFile(
                    file.FullName,
                    relativePath,
                    file.Name,
                    file.Extension.ToLowerInvariant(),
                    fileLength,
                    MusicImportScanner.NormalizeDatabaseTimestamp(lastWriteTimeUtc)));
            }
        }

        files.Sort((a, b) => string.Compare(a.RelativePath, b.RelativePath, StringComparison.Ordinal));
        _folderCoverSignatures = folderCovers.ToDictionary(
            pair => pair.Key,
            pair => Convert.ToHexString(SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(
                string.Join('\n', pair.Value.Order(StringComparer.Ordinal))))),
            StringComparer.Ordinal);
        return files;
    }

    private string? FolderCoverSignature(DiscoveredAudioFile file) =>
        Path.GetDirectoryName(file.FullPath) is { } directory
            ? _folderCoverSignatures.GetValueOrDefault(directory)
            : null;

    private async Task<(AudioMetadata Metadata, byte[]? Sha256)> ReadFileFactsAsync(
        DiscoveredAudioFile file,
        CancellationToken cancellationToken,
        bool skipHash = false)
    {
        await using var stream = new FileStream(
            file.FullPath,
            FileMode.Open,
            FileAccess.Read,
            FileShare.Read | FileShare.Delete,
            64 * 1024,
            FileOptions.Asynchronous | FileOptions.SequentialScan);

        byte[]? sha256 = null;
        if (_settings.ComputeSha256OnScan && !skipHash)
        {
            sha256 = await SHA256.HashDataAsync(stream, cancellationToken);
            stream.Position = 0;
        }

        var metadata = await _metadataExtractor.ExtractAsync(
            stream,
            file.FileName,
            cancellationToken);
        return (metadata, sha256);
    }

    private Task<Track?> LoadTrackedTrackAsync(Guid trackId, CancellationToken cancellationToken) =>
        _context.Tracks
            .Include(t => t.Artist)
            .Include(t => t.Album)
            .SingleOrDefaultAsync(t => t.Id == trackId, cancellationToken);

    private async Task FlushRunProgressAsync(LibrarySyncRun run, CancellationToken cancellationToken)
    {
        try
        {
            if (_context.Database.IsRelational())
            {
                var now = DateTime.UtcNow;
                await _context.LibrarySyncRuns
                    .Where(row => row.Id == run.Id && row.Status == LibrarySyncStatus.Running)
                    .ExecuteUpdateAsync(setters => setters
                        .SetProperty(row => row.ScannedFiles, run.ScannedFiles)
                        .SetProperty(row => row.AddedTracks, run.AddedTracks)
                        .SetProperty(row => row.UpdatedTracks, run.UpdatedTracks)
                        .SetProperty(row => row.MovedTracks, run.MovedTracks)
                        .SetProperty(row => row.MarkedMissingTracks, run.MarkedMissingTracks)
                        .SetProperty(row => row.RestoredTracks, run.RestoredTracks)
                        .SetProperty(row => row.IgnoredFiles, run.IgnoredFiles)
                        .SetProperty(row => row.FailedFiles, run.FailedFiles)
                        .SetProperty(row => row.UpdatedAt, now),
                        cancellationToken);
                return;
            }
            var tracked = await _context.LibrarySyncRuns.FindAsync([run.Id], cancellationToken);
            if (tracked != null && tracked.Status == LibrarySyncStatus.Running)
            {
                tracked.ScannedFiles = run.ScannedFiles;
                tracked.AddedTracks = run.AddedTracks;
                tracked.UpdatedTracks = run.UpdatedTracks;
                tracked.MovedTracks = run.MovedTracks;
                tracked.MarkedMissingTracks = run.MarkedMissingTracks;
                tracked.RestoredTracks = run.RestoredTracks;
                tracked.IgnoredFiles = run.IgnoredFiles;
                tracked.FailedFiles = run.FailedFiles;
                await _context.SaveChangesAsync(cancellationToken);
                _context.ChangeTracker.Clear();
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            _logger.LogDebug(ex, "Skipping transient progress flush for direct library sync {RunId}", run.Id);
        }
    }

    private async Task EnqueueReplacedAssetsAsync(
        HashSet<string> replacedCoverUrls,
        HashSet<string> replacedLyricsUrls,
        CancellationToken cancellationToken)
    {
        if (replacedCoverUrls.Count == 0 && replacedLyricsUrls.Count == 0)
            return;

        var enqueuedAny = false;
        foreach (var oldCoverUrl in replacedCoverUrls)
        {
            if (await _deletionQueue.TryEnqueueCoverIfUnreferencedAsync(
                    oldCoverUrl,
                    cancellationToken: cancellationToken))
            {
                enqueuedAny = true;
            }
        }

        foreach (var oldLyricsUrl in replacedLyricsUrls)
        {
            var stillReferenced = await _context.Tracks
                .AsNoTracking()
                .AnyAsync(t => t.LyricsUrl == oldLyricsUrl, cancellationToken);
            if (!stillReferenced && _deletionQueue.TryEnqueue(oldLyricsUrl))
            {
                enqueuedAny = true;
            }
        }

        replacedCoverUrls.Clear();
        replacedLyricsUrls.Clear();
        if (enqueuedAny)
        {
            await _context.SaveChangesAsync(cancellationToken);
            _context.ChangeTracker.Clear();
        }
    }

    private async Task UpdateExistingTrackFromFileAsync(
        Track track,
        DiscoveredAudioFile file,
        List<string> newAssetPaths,
        Dictionary<string, string> coverUrlByHash,
        Dictionary<string, (byte[] Data, string ContentType)?> folderCoverCache,
        HashSet<string> replacedCoverUrls,
        HashSet<string> replacedLyricsUrls,
        bool overwriteMetadata,
        bool coverOnly,
        CancellationToken cancellationToken)
    {
        var (metadata, sha256) = await ReadFileFactsAsync(file, cancellationToken, skipHash: coverOnly);
        await ApplyExistingTrackUpdateAsync(
            track,
            file,
            metadata,
            sha256,
            newAssetPaths,
            coverUrlByHash,
            folderCoverCache,
            replacedCoverUrls,
            replacedLyricsUrls,
            overwriteMetadata,
            coverOnly,
            cancellationToken);
    }

    private async Task ApplyExistingTrackUpdateAsync(
        Track track,
        DiscoveredAudioFile file,
        AudioMetadata metadata,
        byte[]? sha256,
        List<string> newAssetPaths,
        Dictionary<string, string> coverUrlByHash,
        Dictionary<string, (byte[] Data, string ContentType)?> folderCoverCache,
        HashSet<string> replacedCoverUrls,
        HashSet<string> replacedLyricsUrls,
        bool overwriteMetadata,
        bool coverOnly,
        CancellationToken cancellationToken)
    {
        var fileChanged = track.FileSizeBytes != file.SizeBytes ||
            track.ExternalFileModifiedAt != file.ModifiedAtUtc;

        var (coverData, coverContentType, coverSource) = ResolveCoverData(file, metadata, folderCoverCache);
        var hasCover = coverData != null && coverContentType != null;
        var folderCoverSignature = FolderCoverSignature(file);
        var folderCoverChanged = coverSource == FolderCover && track.CoverSource == FolderCover &&
            !string.Equals(track.FolderCoverSignature, folderCoverSignature, StringComparison.Ordinal);
        var shouldRefreshCover = overwriteMetadata ||
            ((fileChanged || folderCoverChanged) && !track.MetadataLocked && track.CoverSource != ManualCover);
        var shouldWriteCover = hasCover && (track.CoverUrl == null || shouldRefreshCover);
        var embeddedLyricsText = !string.IsNullOrWhiteSpace(metadata.TimedLyrics)
            ? metadata.TimedLyrics
            : metadata.PlainLyrics;
        var embeddedLyricsFormat = !string.IsNullOrWhiteSpace(metadata.TimedLyrics)
            ? "synced"
            : (!string.IsNullOrWhiteSpace(metadata.PlainLyrics) ? "plain" : null);
        var hasEmbeddedLyrics = embeddedLyricsText != null;
        var isProtectedLyrics = track.LyricsInstrumental ||
            string.Equals(track.LyricsSource, "manual", StringComparison.Ordinal);
        var shouldWriteLyrics = !coverOnly && hasEmbeddedLyrics && !isProtectedLyrics &&
            (track.LyricsUrl == null ||
             overwriteMetadata ||
             (fileChanged && string.Equals(track.LyricsSource, "embedded", StringComparison.Ordinal)));

        // Write embedded assets BEFORE mutating the tracked entity so an asset write failure
        // cannot leak partial entity changes into subsequent batch commits.
        string? resolvedCoverUrl = null;
        string? coverCacheKey = null;
        EmbeddedTrackAssetResult? writtenAssets = null;
        var writeCoverBytes = false;
        if (shouldWriteCover || shouldWriteLyrics)
        {
            if (shouldWriteCover)
            {
                coverCacheKey = ComputeCoverCacheKey(coverData!, coverContentType!);
                coverUrlByHash.TryGetValue(coverCacheKey, out resolvedCoverUrl);
            }

            writeCoverBytes = shouldWriteCover && resolvedCoverUrl == null;
            if (writeCoverBytes || shouldWriteLyrics)
            {
                writtenAssets = await _assetWriter.WriteAsync(
                    track.Id,
                    writeCoverBytes ? coverData : null,
                    writeCoverBytes ? coverContentType : null,
                    shouldWriteLyrics ? embeddedLyricsText : null,
                    cancellationToken,
                    allowPlainLyrics: true);
                newAssetPaths.AddRange(writtenAssets.NewObjectPaths);
                if (writeCoverBytes && writtenAssets.CoverUrl != null)
                {
                    resolvedCoverUrl = writtenAssets.CoverUrl;
                    coverUrlByHash[coverCacheKey!] = writtenAssets.CoverUrl;
                }
            }
        }

        if (!coverOnly)
            await ApplyMetadataToTrackAsync(track, file, metadata, sha256, overwriteMetadata, cancellationToken);

        if (shouldWriteLyrics && writtenAssets?.LyricsUrl != null)
        {
            var oldLyricsUrl = track.LyricsUrl;
            track.LyricsUrl = writtenAssets.LyricsUrl;
            track.LyricsSource = "embedded";
            track.LyricsFormat = embeddedLyricsFormat ?? "synced";
            track.LyricsInstrumental = false;
            if (oldLyricsUrl != null && !string.Equals(oldLyricsUrl, writtenAssets.LyricsUrl, StringComparison.Ordinal))
                replacedLyricsUrls.Add(oldLyricsUrl);
        }

        if (shouldWriteCover && resolvedCoverUrl != null)
        {
            var oldCoverUrl = track.CoverUrl;
            track.CoverUrl = resolvedCoverUrl;
            if (track.Album != null &&
                (track.Album.CoverUrl == null ||
                 (shouldRefreshCover && oldCoverUrl != null &&
                  string.Equals(track.Album.CoverUrl, oldCoverUrl, StringComparison.Ordinal))))
            {
                track.Album.CoverUrl = resolvedCoverUrl;
            }
            if (oldCoverUrl != null && !string.Equals(oldCoverUrl, resolvedCoverUrl, StringComparison.Ordinal))
                replacedCoverUrls.Add(oldCoverUrl);
        }

        if (hasCover && (track.CoverSource == null || (shouldWriteCover && resolvedCoverUrl != null)))
            track.CoverSource = coverSource;
        track.FolderCoverSignature = track.CoverSource is ManualCover or EmbeddedCover
            ? null
            : folderCoverSignature;

        if (track.Album != null && track.Album.CoverUrl == null && track.CoverUrl != null)
            track.Album.CoverUrl = track.CoverUrl;

        track.ExternalFileModifiedAt = file.ModifiedAtUtc;
        track.UpdatedAt = DateTime.UtcNow;
    }

    private async Task CreateNewTrackFromFileAsync(
        DiscoveredAudioFile file,
        AudioMetadata metadata,
        byte[]? sha256,
        List<string> newAssetPaths,
        Dictionary<string, string> coverUrlByHash,
        Dictionary<string, (byte[] Data, string ContentType)?> folderCoverCache,
        CancellationToken cancellationToken)
    {
        var trackId = Guid.NewGuid();
        var (coverData, coverContentType, coverSource) = ResolveCoverData(file, metadata, folderCoverCache);
        var hasCover = coverData != null && coverContentType != null;
        string? resolvedCoverUrl = null;
        string? coverCacheKey = null;
        if (hasCover)
        {
            coverCacheKey = ComputeCoverCacheKey(coverData!, coverContentType!);
            coverUrlByHash.TryGetValue(coverCacheKey, out resolvedCoverUrl);
        }

        var embeddedLyricsText = !string.IsNullOrWhiteSpace(metadata.TimedLyrics)
            ? metadata.TimedLyrics
            : metadata.PlainLyrics;
        var embeddedLyricsFormat = !string.IsNullOrWhiteSpace(metadata.TimedLyrics)
            ? "synced"
            : (!string.IsNullOrWhiteSpace(metadata.PlainLyrics) ? "plain" : null);

        // Write embedded assets BEFORE creating Artist/Album/Track entities so a storage error
        // never leaves orphan entities attached to DbContext.
        var writeCoverBytes = hasCover && resolvedCoverUrl == null;
        var assets = await _assetWriter.WriteAsync(
            trackId,
            writeCoverBytes ? coverData : null,
            writeCoverBytes ? coverContentType : null,
            embeddedLyricsText,
            cancellationToken,
            allowPlainLyrics: true);

        newAssetPaths.AddRange(assets.NewObjectPaths);
        if (writeCoverBytes && assets.CoverUrl != null)
        {
            resolvedCoverUrl = assets.CoverUrl;
            coverUrlByHash[coverCacheKey!] = assets.CoverUrl;
        }

        var artist = await GetOrCreateArtistAsync(metadata.Artist, cancellationToken);
        var albumArtist = !string.IsNullOrWhiteSpace(metadata.AlbumArtist)
            ? await GetOrCreateArtistAsync(metadata.AlbumArtist, cancellationToken)
            : artist;
        var album = await GetOrCreateAlbumAsync(metadata.Album, albumArtist, metadata.Year, cancellationToken);

        var track = new Track
        {
            Id = trackId,
            Title = Truncate(
                string.IsNullOrWhiteSpace(metadata.Title)
                    ? Path.GetFileNameWithoutExtension(file.FileName)
                    : metadata.Title.Trim(),
                512),
            DurationSeconds = metadata.ExactDurationMilliseconds is > 0
                ? checked((int)Math.Round(metadata.ExactDurationMilliseconds.Value / 1000d))
                : metadata.DurationSeconds,
            FilePath = BuildExternalTrackKey(file.RelativePath),
            AudioStorageKind = AudioStorageKind.ExternalLibrary,
            ExternalRelativePath = file.RelativePath,
            ExternalFileModifiedAt = file.ModifiedAtUtc,
            BitRate = metadata.BitRateKbps ?? metadata.BitRate,
            Format = metadata.Container ?? file.Extension.TrimStart('.'),
            ContentSha256 = sha256,
            FileSizeBytes = file.SizeBytes,
            OriginalFileName = Truncate(file.FileName, 512),
            Codec = TruncateNullable(metadata.Codec, 32),
            Container = TruncateNullable(metadata.Container ?? file.Extension.TrimStart('.'), 32),
            IsLossless = metadata.IsLossless,
            SampleRateHz = metadata.SampleRateHz,
            BitDepth = metadata.BitDepth,
            Channels = metadata.Channels,
            BitRateKbps = metadata.BitRateKbps ?? (metadata.BitRate > 0 ? metadata.BitRate : null),
            ExactDurationMilliseconds = metadata.ExactDurationMilliseconds,
            TrackNumber = metadata.TrackNumber,
            DiscNumber = metadata.DiscNumber,
            Artist = artist,
            ArtistId = artist?.Id,
            Album = album,
            AlbumId = album?.Id,
            CoverUrl = resolvedCoverUrl,
            CoverSource = resolvedCoverUrl == null ? null : coverSource,
            FolderCoverSignature = coverSource == EmbeddedCover ? null : FolderCoverSignature(file),
            AlbumArtistTagged = !string.IsNullOrWhiteSpace(metadata.AlbumArtist),
            LyricsUrl = assets.LyricsUrl,
            LyricsSource = assets.LyricsUrl == null ? null : "embedded",
            LyricsFormat = assets.LyricsUrl == null ? null : (embeddedLyricsFormat ?? "synced")
        };

        if (album != null && album.CoverUrl == null && resolvedCoverUrl != null)
            album.CoverUrl = resolvedCoverUrl;
        _context.Tracks.Add(track);
    }

    private static readonly string[] FolderCoverBaseNames = ["cover", "folder", "front", "album"];
    private static readonly string[] FolderCoverExtensions = [".jpg", ".jpeg", ".png", ".webp"];

    private const int MaxFolderCoverCacheEntries = 4;

    private static (byte[]? Data, string? ContentType, string? Source) ResolveCoverData(
        DiscoveredAudioFile file,
        AudioMetadata metadata,
        Dictionary<string, (byte[] Data, string ContentType)?> folderCoverCache)
    {
        if (EmbeddedTrackAssetWriter.TryDetectSupportedCover(
                metadata.CoverData,
                metadata.CoverContentType,
                out var embeddedContentType))
        {
            return (metadata.CoverData, embeddedContentType, EmbeddedCover);
        }

        var directory = Path.GetDirectoryName(file.FullPath);
        if (string.IsNullOrEmpty(directory))
            return (null, null, null);

        if (!folderCoverCache.TryGetValue(directory, out var folderCover))
        {
            // Discovered files are sorted by relative path, so album directories are
            // visited contiguously. Keep the raw-byte cache small to prevent OOM on large libraries.
            if (folderCoverCache.Count >= MaxFolderCoverCacheEntries)
                folderCoverCache.Clear();
            folderCover = TryReadFolderCover(directory);
            folderCoverCache[directory] = folderCover;
        }

        return folderCover.HasValue
            ? (folderCover.Value.Data, folderCover.Value.ContentType, FolderCover)
            : (null, null, null);
    }

    private static bool IsFolderCoverCandidate(string fileName, long length) =>
        length is > 0 and <= EmbeddedTrackAssetWriter.MaxCoverBytes &&
        FolderCoverBaseNames.Contains(
            Path.GetFileNameWithoutExtension(fileName).Normalize(System.Text.NormalizationForm.FormC),
            StringComparer.OrdinalIgnoreCase) &&
        FolderCoverExtensions.Contains(Path.GetExtension(fileName), StringComparer.OrdinalIgnoreCase);

    private static (byte[] Data, string ContentType)? TryReadFolderCover(string directoryPath)
    {
        try
        {
            var dirInfo = new DirectoryInfo(directoryPath);
            if (!dirInfo.Exists || MusicImportPathPolicy.IsReparsePoint(dirInfo))
                return null;

            FileInfo[] candidates;
            try
            {
                candidates = dirInfo.EnumerateFiles()
                    .Where(candidate =>
                        !ShouldIgnoreFileName(candidate.Name) &&
                        !MusicImportPathPolicy.IsReparsePoint(candidate) &&
                        candidate.Length is > 0 and <= EmbeddedTrackAssetWriter.MaxCoverBytes)
                    .ToArray();
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                return null;
            }

            foreach (var baseName in FolderCoverBaseNames)
            {
                foreach (var ext in FolderCoverExtensions)
                {
                    var expected = baseName + ext;
                    var match = candidates.FirstOrDefault(candidate =>
                        candidate.Name.Normalize(System.Text.NormalizationForm.FormC)
                            .Equals(expected, StringComparison.OrdinalIgnoreCase));
                    if (match == null) continue;
                    try
                    {
                        var bytes = File.ReadAllBytes(match.FullName);
                        if (EmbeddedTrackAssetWriter.TryDetectSupportedCover(bytes, null, out var detectedType))
                            return (bytes, detectedType);
                    }
                    catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                    {
                        // Ignore unreadable folder artwork and continue scanning remaining candidates.
                    }
                }
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // Ignore directory errors.
        }
        return null;
    }

    private static string ComputeCoverCacheKey(byte[] coverData, string contentType) =>
        $"{contentType.Trim().ToLowerInvariant()}:{Convert.ToHexString(SHA256.HashData(coverData))}";

    private async Task ApplyMetadataToTrackAsync(
        Track track,
        DiscoveredAudioFile file,
        AudioMetadata metadata,
        byte[]? sha256,
        bool overwriteMetadata,
        CancellationToken cancellationToken)
    {
        track.AlbumArtistTagged = !string.IsNullOrWhiteSpace(metadata.AlbumArtist);
        if (!track.MetadataLocked || overwriteMetadata)
        {
            if (track.AlbumId is { } previousAlbumId) _releasedAlbumIds.Add(previousAlbumId);
            if (track.ArtistId is { } previousArtistId) _releasedArtistIds.Add(previousArtistId);
            var artist = await GetOrCreateArtistAsync(metadata.Artist, cancellationToken);
            var albumArtist = !string.IsNullOrWhiteSpace(metadata.AlbumArtist)
                ? await GetOrCreateArtistAsync(metadata.AlbumArtist, cancellationToken)
                : artist;
            var album = await GetOrCreateAlbumAsync(metadata.Album, albumArtist, metadata.Year, cancellationToken);
            track.Title = Truncate(
                string.IsNullOrWhiteSpace(metadata.Title)
                    ? Path.GetFileNameWithoutExtension(file.FileName)
                    : metadata.Title.Trim(),
                512);
            track.Artist = artist;
            track.ArtistId = artist?.Id;
            track.Album = album;
            track.AlbumId = album?.Id;
            track.MetadataLocked = false;
        }
        track.DurationSeconds = metadata.ExactDurationMilliseconds is > 0
            ? checked((int)Math.Round(metadata.ExactDurationMilliseconds.Value / 1000d))
            : metadata.DurationSeconds;
        track.BitRate = metadata.BitRateKbps ?? metadata.BitRate;
        track.Format = metadata.Container ?? file.Extension.TrimStart('.');
        var fileChanged = track.FileSizeBytes != file.SizeBytes ||
            track.ExternalFileModifiedAt != file.ModifiedAtUtc;
        if (sha256 != null)
            track.ContentSha256 = sha256;
        else if (fileChanged)
            track.ContentSha256 = null;
        track.FileSizeBytes = file.SizeBytes;
        track.OriginalFileName = Truncate(file.FileName, 512);
        track.Codec = TruncateNullable(metadata.Codec, 32);
        track.Container = TruncateNullable(metadata.Container ?? file.Extension.TrimStart('.'), 32);
        track.IsLossless = metadata.IsLossless;
        track.SampleRateHz = metadata.SampleRateHz;
        track.BitDepth = metadata.BitDepth;
        track.Channels = metadata.Channels;
        track.BitRateKbps = metadata.BitRateKbps ?? (metadata.BitRate > 0 ? metadata.BitRate : null);
        track.ExactDurationMilliseconds = metadata.ExactDurationMilliseconds;
        track.TrackNumber = metadata.TrackNumber;
        track.DiscNumber = metadata.DiscNumber;
    }

    private static ExistingTrackSnapshot? FindMovedCandidate(
        List<ExistingTrackSnapshot> disappearedCandidates,
        HashSet<Guid> reclaimedIds,
        DiscoveredAudioFile file,
        AudioMetadata metadata,
        byte[]? sha256)
    {
        if (sha256 != null)
        {
            var byHash = disappearedCandidates.Where(candidate =>
                !reclaimedIds.Contains(candidate.Id) &&
                candidate.ContentSha256 != null &&
                candidate.ContentSha256.SequenceEqual(sha256)).Take(2).ToArray();
            if (byHash.Length != 0) return byHash.Length == 1 ? byHash[0] : null;
        }

        var normalizedTitle = (string.IsNullOrWhiteSpace(metadata.Title)
            ? Path.GetFileNameWithoutExtension(file.FileName)
            : metadata.Title).Trim();
        var durationMs = metadata.ExactDurationMilliseconds;

        var matches = disappearedCandidates.Where(candidate =>
            !reclaimedIds.Contains(candidate.Id) &&
            (sha256 == null || candidate.ContentSha256 == null) &&
            string.Equals(candidate.ArtistName, metadata.Artist?.Trim(), StringComparison.OrdinalIgnoreCase) &&
            candidate.FileSizeBytes == file.SizeBytes &&
            (durationMs.HasValue && candidate.ExactDurationMilliseconds.HasValue
                ? candidate.ExactDurationMilliseconds == durationMs
                : candidate.DurationSeconds == metadata.DurationSeconds) &&
            string.Equals(candidate.Title, normalizedTitle, StringComparison.OrdinalIgnoreCase)).Take(2).ToArray();
        return matches.Length == 1 ? matches[0] : null;
    }

    private async Task<Artist?> GetOrCreateArtistAsync(
        string? name,
        CancellationToken cancellationToken)
    {
        var normalized = TruncateNullable(name, 512);
        if (string.IsNullOrEmpty(normalized)) return null;

        var local = _context.Artists.Local.FirstOrDefault(candidate =>
            string.Equals(candidate.Name, normalized, StringComparison.OrdinalIgnoreCase));
        if (local != null) return local;

        var lowered = normalized.ToLowerInvariant();
        var artist = await _context.Artists.FirstOrDefaultAsync(
            candidate => candidate.Name.ToLower() == lowered,
            cancellationToken);
        if (artist != null) return artist;

        artist = new Artist { Name = normalized };
        _context.Artists.Add(artist);
        return artist;
    }

    private async Task<Album?> GetOrCreateAlbumAsync(
        string? title,
        Artist? artist,
        int? year,
        CancellationToken cancellationToken)
    {
        var normalized = TruncateNullable(title, 512);
        if (string.IsNullOrEmpty(normalized)) return null;

        var artistId = artist?.Id;
        var local = _context.Albums.Local.FirstOrDefault(candidate =>
            candidate.ArtistId == artistId &&
            string.Equals(candidate.Title, normalized, StringComparison.OrdinalIgnoreCase));
        if (local != null)
        {
            local.Year ??= year;
            return local;
        }

        var lowered = normalized.ToLowerInvariant();
        var album = await _context.Albums.FirstOrDefaultAsync(
            candidate => candidate.ArtistId == artistId &&
                candidate.Title.ToLower() == lowered,
            cancellationToken);
        if (album != null)
        {
            album.Year ??= year;
            return album;
        }

        album = new Album { Title = normalized, Artist = artist, ArtistId = artistId, Year = year };
        _context.Albums.Add(album);
        return album;
    }

    private static bool IsRowDataConstraintException(DbUpdateException exception)
    {
        if (exception is DbUpdateConcurrencyException)
            return false;

        if (exception.InnerException is Npgsql.PostgresException pg)
        {
            var state = pg.SqlState ?? string.Empty;
            // 22xxx: data exception (e.g. invalid UTF-8 / NUL byte / numeric overflow)
            // 23xxx: integrity constraint violation (e.g. unique path conflict)
            // 54000: program limit exceeded (e.g. B-tree index row size exceeded)
            return state.StartsWith("22", StringComparison.Ordinal) ||
                state.StartsWith("23", StringComparison.Ordinal) ||
                string.Equals(state, "54000", StringComparison.Ordinal);
        }

        // Transient transport/connection failures must fail the sync run rather than
        // being misclassified as per-file errors.
        return exception.InnerException is not (Npgsql.NpgsqlException or TimeoutException or IOException);
    }

    private static string BuildExternalTrackKey(string relativePath) =>
        $"external://{relativePath}";

    private static string Truncate(string value, int maxLength)
    {
        var sanitized = (value.Contains('\0', StringComparison.Ordinal)
            ? value.Replace("\0", string.Empty, StringComparison.Ordinal)
            : value).Normalize(System.Text.NormalizationForm.FormC);
        return sanitized.Length <= maxLength ? sanitized : sanitized[..maxLength];
    }

    private static string? TruncateNullable(string? value, int maxLength)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var trimmed = (value.Contains('\0', StringComparison.Ordinal)
            ? value.Replace("\0", string.Empty, StringComparison.Ordinal)
            : value).Trim().Normalize(System.Text.NormalizationForm.FormC);
        if (trimmed.Length == 0) return null;
        return trimmed.Length <= maxLength ? trimmed : trimmed[..maxLength];
    }

    private static LibrarySyncRunDto MapRun(LibrarySyncRun run) => new(
        run.Id,
        run.Trigger.ToString().ToLowerInvariant(),
        run.FullRescan,
        run.Status.ToString().ToLowerInvariant(),
        run.ScannedFiles,
        run.AddedTracks,
        run.UpdatedTracks,
        run.MovedTracks,
        run.MarkedMissingTracks,
        run.RestoredTracks,
        run.IgnoredFiles,
        run.FailedFiles,
        run.ErrorSummary,
        run.CreatedAt,
        run.StartedAt,
        run.CompletedAt,
        run.FailureDetailsJson is { } json
            ? JsonSerializer.Deserialize<LibrarySyncFileFailureDto[]>(json)
            : [],
        run.OverwriteMetadata,
        run.ForceMissing,
        run.MissingCircuitBreakerTripped,
        run.IgnoredDetailsJson is { } ignoredJson
            ? JsonSerializer.Deserialize<LibrarySyncIgnoredGroupDto[]>(ignoredJson)
            : [],
        run.PendingMissingTracks,
        run.PendingMissingPathsJson is { } pendingJson
            ? JsonSerializer.Deserialize<string[]>(pendingJson)
            : []);

    private sealed record DiscoveredAudioFile(
        string FullPath,
        string RelativePath,
        string FileName,
        string Extension,
        long SizeBytes,
        DateTime ModifiedAtUtc);

    private sealed record ExistingTrackSnapshot(
        Guid Id,
        string? ExternalRelativePath,
        long? FileSizeBytes,
        DateTime? ExternalFileModifiedAt,
        DateTime? MissingSince,
        byte[]? ContentSha256,
        string Title,
        string? ArtistName,
        int DurationSeconds,
        long? ExactDurationMilliseconds,
        string? CoverSource,
        string? FolderCoverSignature);
}
