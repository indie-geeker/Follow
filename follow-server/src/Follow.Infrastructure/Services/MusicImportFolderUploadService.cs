using System.Buffers;
using System.Security.Cryptography;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Services;

// Limits all in-flight upload buffers, including requests from different administrators.
public sealed class MusicImportUploadGate
{
    public SemaphoreSlim Transfers { get; } = new(3, 3);
    private readonly SemaphoreSlim[] _files = Enumerable.Range(0, 64).Select(_ => new SemaphoreSlim(1, 1)).ToArray();
    public SemaphoreSlim ForFile(Guid id) => _files[(id.GetHashCode() & int.MaxValue) % _files.Length];
}

public sealed class MusicImportFolderUploadService(
    FollowDbContext context,
    MusicImportRuntimeSettings settings,
    IStorageService storage,
    AudioFingerprintCapabilityState fingerprint,
    MusicImportUploadGate gate,
    LibraryRuntimeSettings? librarySettings = null)
{
    public const int ChunkSize = 8 * 1024 * 1024;
    public const long MaximumFolderBytes = 100L * 1024 * 1024 * 1024;
    public const int MaximumFileCount = 100_000;
    private static readonly TimeSpan Retention = TimeSpan.FromDays(7);
    private static readonly TimeSpan WriteDeadline = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan CleanupFence = TimeSpan.FromMinutes(15);

    public async Task<MusicImportFolderUploadDto> CreateAsync(
        Guid userId, CreateMusicImportFolderUploadRequest request, CancellationToken cancellationToken = default)
    {
        EnsureEnabled();
        var key = request.ClientRequestId?.Trim();
        var name = request.FolderName;
        if (string.IsNullOrEmpty(key) || key.Length > 64 || string.IsNullOrWhiteSpace(name) || name.Length > 128 ||
            name.IndexOfAny(['/', '\\']) >= 0 || name.Any(char.IsControl))
            throw new DomainValidationException("文件夹名称或任务标识无效。");
        if (request.FileCount is < 1 or > MaximumFileCount || request.TotalBytes < request.FileCount ||
            request.TotalBytes > MaximumFolderBytes ||
            (request.TotalBytes + request.FileCount - 1) / request.FileCount > settings.MaximumFileBytes)
            throw new DomainValidationException("每批最多 100000 个文件、100GB，请分批上传。");
        var existing = await context.MusicImportFolderUploads.Include(x => x.Batch)
            .SingleOrDefaultAsync(x => x.Batch.RequestedByUserId == userId && x.Batch.ClientRequestId == key, cancellationToken);
        if (existing != null)
        {
            if (existing.FolderName != name || existing.ExpectedFileCount != request.FileCount || existing.ExpectedBytes != request.TotalBytes)
                throw new DomainConflictException("任务标识已用于不同的文件夹清单。");
            return await ToDtoAsync(existing, cancellationToken);
        }
        if (await context.MusicImportBatches.AnyAsync(x => x.RequestedByUserId == userId && x.ClientRequestId == key, cancellationToken))
            throw new DomainConflictException("任务标识已用于其他导入任务。");
        var now = DateTime.UtcNow;
        var batch = new MusicImportBatch
        {
            RequestedByUserId = userId, ClientRequestId = key, SourceKind = MusicImportSourceKind.BrowserStaging,
            RelativeDirectory = name, AutoStart = true, Status = MusicImportBatchStatus.Analyzing,
            DiscoveredFileCount = request.FileCount, TotalBytes = request.TotalBytes, StartedAt = now
        };
        var upload = new MusicImportFolderUpload
        {
            Id = batch.Id, Batch = batch, FolderName = name, ExpectedFileCount = request.FileCount,
            ExpectedBytes = request.TotalBytes, ExpiresAt = now + Retention
        };
        context.MusicImportFolderUploads.Add(upload);
        try
        {
            await context.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException
            { SqlState: Npgsql.PostgresErrorCodes.UniqueViolation, ConstraintName: MusicImportService.BatchRequestUniqueConstraintName })
        {
            context.ChangeTracker.Clear();
            var winner = await context.MusicImportFolderUploads.Include(x => x.Batch)
                .SingleOrDefaultAsync(x => x.Batch.RequestedByUserId == userId && x.Batch.ClientRequestId == key, cancellationToken);
            if (winner == null || winner.FolderName != name || winner.ExpectedFileCount != request.FileCount || winner.ExpectedBytes != request.TotalBytes)
                throw new DomainConflictException("任务标识已用于不同的文件夹清单。", ex);
            return await ToDtoAsync(winner, cancellationToken);
        }
        return await ToDtoAsync(upload, cancellationToken);
    }

    public async Task<MusicImportFolderUploadDto> GetAsync(Guid userId, Guid id, CancellationToken cancellationToken = default) =>
        await ToDtoAsync(await LoadAsync(userId, id, cancellationToken), cancellationToken);

    public async Task<MusicImportUploadFilePageDto> GetFilesAsync(
        Guid userId, Guid id, int page = 1, int pageSize = 50, CancellationToken cancellationToken = default)
    {
        var offset = PaginationPolicy.GetOffset(page, pageSize);
        await LoadAsync(userId, id, cancellationToken);
        var query = context.MusicImportUploadFiles.AsNoTracking().Where(x => x.UploadId == id);
        var count = await query.CountAsync(cancellationToken);
        var files = await query.OrderBy(x => x.RelativePath).ThenBy(x => x.Id)
            .Skip(offset).Take(pageSize).ToArrayAsync(cancellationToken);
        return new(files.Select(file => new MusicImportUploadFileDto(file.Id, file.RelativePath, file.Length, file.LastModifiedMilliseconds, file.CompletedAt != null, [])).ToArray(), page, pageSize, count);
    }

    public async Task<MusicImportUploadFileDto> GetFileAsync(
        Guid userId, Guid id, Guid fileId, CancellationToken cancellationToken = default) =>
        ToFileDto(await LoadFileAsync(userId, id, fileId, cancellationToken));

    public async Task<MusicImportFolderUploadDto> RegisterFilesAsync(
        Guid userId, Guid id, RegisterMusicImportUploadFilesRequest request, CancellationToken cancellationToken = default)
    {
        EnsureEnabled();
        var upload = await LoadAsync(userId, id, cancellationToken);
        EnsureActive(upload);
        if (request.Files == null || request.Files.Count is < 1 or > 200)
            throw new DomainValidationException("每次登记 1–200 个文件。");
        var normalized = request.Files.Select(NormalizeFile).ToArray();
        if (normalized.Select(x => x.RelativePath).Distinct(StringComparer.Ordinal).Count() != normalized.Length)
            throw new DomainValidationException("文件清单包含重复路径。");
        var paths = normalized.Select(x => x.RelativePath).ToArray();
        var existing = await context.MusicImportUploadFiles.Where(x => x.UploadId == id && paths.Contains(x.RelativePath))
            .ToDictionaryAsync(x => x.RelativePath, cancellationToken);
        var added = normalized.Where(x => !existing.ContainsKey(x.RelativePath)).ToArray();
        foreach (var file in normalized)
            if (existing.TryGetValue(file.RelativePath, out var old) &&
                (old.Length != file.Length || old.LastModifiedMilliseconds != file.LastModifiedMilliseconds))
                throw new DomainConflictException($"文件已发生变化：{file.RelativePath}，请创建新任务。");
        if (upload.ManifestSealedAt != null && added.Length > 0)
            throw new DomainConflictException("文件清单已确认，不能继续添加文件。");
        var count = await context.MusicImportUploadFiles.CountAsync(x => x.UploadId == id, cancellationToken);
        var bytes = await context.MusicImportUploadFiles.Where(x => x.UploadId == id).SumAsync(x => x.Length, cancellationToken);
        if (count + added.Length > upload.ExpectedFileCount || bytes + added.Sum(x => x.Length) > upload.ExpectedBytes)
            throw new DomainValidationException("文件数量或大小超出任务清单。");
        foreach (var candidate in added)
        {
            var itemId = Guid.NewGuid();
            var name = candidate.RelativePath.Split('/')[^1];
            var extension = Path.GetExtension(name).ToLowerInvariant();
            var source = ImportObjectPath.BuildStaging(itemId, extension);
            var item = new MusicImportItem
            {
                Id = itemId, Batch = upload.Batch, BatchId = id, SourceKind = MusicImportSourceKind.BrowserStaging,
                RelativePath = candidate.RelativePath, OriginalFileName = name, Extension = extension, SizeBytes = candidate.Length,
                SourceModifiedAt = MusicImportScanner.NormalizeDatabaseTimestamp(DateTime.UtcNow),
                SourceReference = source, StagingObjectPath = source, Stage = MusicImportItemStage.Uploading
            };
            context.MusicImportUploadFiles.Add(new MusicImportUploadFile
            {
                Id = itemId, Item = item, Upload = upload, UploadId = id, RelativePath = candidate.RelativePath,
                Length = candidate.Length, LastModifiedMilliseconds = candidate.LastModifiedMilliseconds
            });
        }
        upload.ExpiresAt = DateTime.UtcNow + Retention;
        await context.SaveChangesAsync(cancellationToken);
        return await ToDtoAsync(upload, cancellationToken);
    }

    public async Task<MusicImportFolderUploadDto> SealManifestAsync(Guid userId, Guid id, CancellationToken cancellationToken = default)
    {
        EnsureEnabled();
        var upload = await LoadAsync(userId, id, cancellationToken);
        EnsureActive(upload);
        var count = await context.MusicImportUploadFiles.CountAsync(x => x.UploadId == id, cancellationToken);
        var bytes = await context.MusicImportUploadFiles.Where(x => x.UploadId == id).SumAsync(x => x.Length, cancellationToken);
        if (count != upload.ExpectedFileCount || bytes != upload.ExpectedBytes)
            throw new DomainConflictException("文件清单不完整，请重新选择原文件夹。");
        upload.ManifestSealedAt ??= DateTime.UtcNow;
        upload.ExpiresAt = DateTime.UtcNow + Retention;
        await context.SaveChangesAsync(cancellationToken);
        return await ToDtoAsync(upload, cancellationToken);
    }

    public async Task<MusicImportUploadPartDto> PutPartAsync(
        Guid userId, Guid id, Guid fileId, int partNumber, long length, string sha256, Stream body,
        CancellationToken cancellationToken = default)
    {
        EnsureEnabled();
        if (length is < 1 or > ChunkSize || sha256 == null || sha256.Length != 64 || !sha256.All(Uri.IsHexDigit))
            throw new DomainValidationException("分片长度或校验值无效。");
        sha256 = sha256.ToLowerInvariant();
        var fileLock = gate.ForFile(fileId);
        var transferAcquired = false;
        await fileLock.WaitAsync(cancellationToken);
        try
        {
            await gate.Transfers.WaitAsync(cancellationToken); transferAcquired = true;
            var file = await LoadFileAsync(userId, id, fileId, cancellationToken);
            EnsureActive(file.Upload);
            if (file.Upload.ManifestSealedAt == null) throw new DomainConflictException("请先确认完整文件清单。");
            var offset = (long)partNumber * ChunkSize;
            if (partNumber < 0 || offset >= file.Length || length != Math.Min(ChunkSize, file.Length - offset))
                throw new DomainValidationException("分片序号或长度与文件清单不符。");
            var old = file.Parts.SingleOrDefault(x => x.PartNumber == partNumber);
            if (old != null && old.Sha256 != sha256)
                throw new DomainConflictException("分片内容与已登记内容不同，请重新选择原文件或创建新任务。");
            if (old?.StoredAt != null) return new(partNumber, length, old.Sha256);
            if (file.CompletedAt != null || file.CompletionLeaseUntil > DateTime.UtcNow)
                throw new DomainConflictException("文件已完成或正在合并，暂时不能写入分片。");
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            deadline.CancelAfter(WriteDeadline);
            var buffer = ArrayPool<byte>.Shared.Rent(checked((int)length));
            try
            {
                try
                {
                    await body.ReadExactlyAsync(buffer.AsMemory(0, (int)length), deadline.Token);
                }
                catch (EndOfStreamException)
                {
                    throw new DomainValidationException("分片数据不完整，请重试。");
                }
                if (await body.ReadAsync(buffer.AsMemory(0, 1), deadline.Token) != 0)
                    throw new DomainValidationException("分片数据超过声明长度。");
                var actual = Convert.ToHexStringLower(SHA256.HashData(buffer.AsSpan(0, (int)length)));
                if (actual != sha256) throw new DomainValidationException("分片校验失败，请重试。");
                await EnsureStillActiveAsync(userId, id, deadline.Token);
                var part = old ?? new MusicImportUploadPart
                {
                    FileId = fileId, File = file, PartNumber = partNumber, Length = length, Sha256 = sha256,
                    ObjectPath = $"tracks/staging/{fileId:N}/parts/{partNumber}/{sha256}"
                };
                // Record the immutable object key before writing, so crashed and late writes remain discoverable.
                if (old == null) { context.MusicImportUploadParts.Add(part); await context.SaveChangesAsync(deadline.Token); }
                var wroteObject = false;
                try
                {
                    await using var stream = new MemoryStream(buffer, 0, (int)length, writable: false);
                    await storage.WriteObjectAsync(part.ObjectPath, stream, length, "application/octet-stream", deadline.Token);
                    wroteObject = true;
                    await EnsureStillActiveAsync(userId, id, deadline.Token);
                    part.StoredAt = DateTime.UtcNow;
                    await context.SaveChangesAsync(deadline.Token);
                }
                catch
                {
                    if (wroteObject)
                    {
                        var deletionQueue = new StorageDeletionQueue(context);
                        await deletionQueue.CompensateUploadAsync(storage, part.ObjectPath);
                    }
                    throw;
                }
                await TouchAsync(id, deadline.Token);
                return new(partNumber, length, sha256);
            }
            finally { ArrayPool<byte>.Shared.Return(buffer); }
        }
        finally { if (transferAcquired) gate.Transfers.Release(); fileLock.Release(); }
    }

    public async Task<MusicImportUploadFileDto> CompleteFileAsync(Guid userId, Guid id, Guid fileId, CancellationToken cancellationToken = default, byte[]? sidecar = null)
    {
        EnsureEnabled();
        var fileLock = gate.ForFile(fileId);
        var transferAcquired = false;
        var claimedLease = false;
        var completedPersisted = false;
        string? writtenSourceObject = null;
        await fileLock.WaitAsync(cancellationToken);
        try
        {
            await gate.Transfers.WaitAsync(cancellationToken); transferAcquired = true;
            var file = await LoadFileAsync(userId, id, fileId, cancellationToken);
            if (file.CompletedAt != null) return ToFileDto(file);
            EnsureActive(file.Upload);
            if (file.CompletionLeaseUntil > DateTime.UtcNow) throw new DomainConflictException("文件正在合并，请稍后重试。");
            var count = checked((int)((file.Length + ChunkSize - 1) / ChunkSize));
            var parts = file.Parts.Where(x => x.StoredAt != null).OrderBy(x => x.PartNumber).ToArray();
            if (parts.Length != count || parts.Where((x, index) => x.PartNumber != index).Any() || parts.Sum(x => x.Length) != file.Length)
                throw new DomainConflictException("文件分片不完整，请继续上传。");
            file.CompletionLeaseUntil = DateTime.UtcNow + CleanupFence;
            await context.SaveChangesAsync(cancellationToken);
            claimedLease = true;
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            deadline.CancelAfter(WriteDeadline);
            await using var source = new UploadPartReadStream(storage, parts, file.Length);
            AudioFilePolicy.TryGetCanonicalContentType(file.Item.OriginalFileName, out var contentType);
            writtenSourceObject = file.Item.SourceReference!;
            await storage.WriteObjectAsync(writtenSourceObject, source, file.Length, contentType, deadline.Token);
            var stored = await storage.GetObjectMetadataAsync(writtenSourceObject, deadline.Token);
            if (stored == null || stored.Length != file.Length || string.IsNullOrEmpty(stored.ETag))
                throw new IOException("合并后的文件校验失败。");
            await EnsureStillActiveAsync(userId, id, deadline.Token);
            file.Item.StagedSidecarLyrics = sidecar is { Length: <= LyricsText.MaximumBytes }
                ? SidecarLyrics.Decode(sidecar)?.Content
                : null;
            file.Item.SourceETag = stored.ETag;
            file.Item.Stage = MusicImportItemStage.None;
            file.Item.NextAttemptAt = DateTime.UtcNow;
            file.CompletedAt = DateTime.UtcNow;
            file.CompletionLeaseUntil = null;
            QueueParts(parts);
            await context.SaveChangesAsync(deadline.Token);
            completedPersisted = true;
            await TouchAsync(id, deadline.Token);
            return ToFileDto(file);
        }
        catch
        {
            if (!completedPersisted && writtenSourceObject != null)
            {
                var deletionQueue = new StorageDeletionQueue(context);
                await deletionQueue.CompensateUploadAsync(storage, writtenSourceObject);
            }
            // A lease bounds late writes after process loss. A retry waits for its expiry.
            if (claimedLease && !completedPersisted)
            {
                context.ChangeTracker.Clear();
                var current = await context.MusicImportUploadFiles.FindAsync([fileId], CancellationToken.None);
                if (current != null && current.CompletedAt == null)
                {
                    current.CompletionLeaseUntil = null;
                    await context.SaveChangesAsync(CancellationToken.None);
                }
            }
            throw;
        }
        finally { if (transferAcquired) gate.Transfers.Release(); fileLock.Release(); }
    }

    public async Task<MusicImportFolderUploadDto> CompleteAsync(Guid userId, Guid id, CancellationToken cancellationToken = default)
    {
        EnsureEnabled();
        var upload = await LoadAsync(userId, id, cancellationToken);
        if (upload.CompletedAt != null) return await ToDtoAsync(upload, cancellationToken);
        EnsureActive(upload);
        if (upload.ManifestSealedAt == null ||
            await context.MusicImportUploadFiles.CountAsync(x => x.UploadId == id && x.CompletedAt != null, cancellationToken) != upload.ExpectedFileCount)
            throw new DomainConflictException("仍有文件未上传完成。");
        upload.CompletedAt = DateTime.UtcNow;
        upload.Batch.ScanCompletedAt = upload.CompletedAt;
        await context.SaveChangesAsync(cancellationToken);
        return await ToDtoAsync(upload, cancellationToken);
    }

    public async Task<MusicImportFolderUploadDto> CancelAsync(Guid userId, Guid id, CancellationToken cancellationToken = default)
    {
        EnsureEnabled();
        var upload = await LoadAsync(userId, id, cancellationToken);
        if (upload.CompletedAt != null) throw new DomainConflictException("上传已完成，请在导入任务中管理后续处理。");
        await CloseAsync(upload, cancellationToken);
        return await ToDtoAsync(upload, cancellationToken);
    }

    public async Task<int> CleanupExpiredAsync(CancellationToken cancellationToken = default)
    {
        var now = DateTime.UtcNow;
        var uploads = await context.MusicImportFolderUploads.AsNoTracking()
            .Where(x => x.CompletedAt == null && x.ClosedAt == null &&
                (x.ExpiresAt <= now || x.Batch.Status == MusicImportBatchStatus.Cancelled || x.Batch.Status == MusicImportBatchStatus.CancelRequested))
            .OrderBy(x => x.ExpiresAt).Take(20).Select(x => x.Id).ToArrayAsync(cancellationToken);
        foreach (var uploadId in uploads)
        {
            var upload = await context.MusicImportFolderUploads.Include(x => x.Batch)
                .SingleOrDefaultAsync(x => x.Id == uploadId, cancellationToken);
            if (upload != null) await CloseAsync(upload, cancellationToken);
        }
        var closed = await context.MusicImportFolderUploads.AsNoTracking()
            .Where(x => x.ClosedAt != null && x.Files.Any(file => file.CleanupQueuedAt == null))
            .OrderBy(x => x.ClosedAt).Take(20).Select(x => x.Id).ToArrayAsync(cancellationToken);
        foreach (var id in closed) await QueueClosedFilesAsync(id, cancellationToken);
        return uploads.Length;
    }

    private async Task CloseAsync(MusicImportFolderUpload upload, CancellationToken cancellationToken)
    {
        if (upload.ClosedAt != null) { await QueueClosedFilesAsync(upload.Id, cancellationToken); return; }
        upload.ClosedAt = DateTime.UtcNow;
        if (upload.Batch.Status is not MusicImportBatchStatus.CancelRequested and not MusicImportBatchStatus.Cancelled)
        {
            MusicImportStateMachine.EnsureTransition(upload.Batch.Status, MusicImportBatchStatus.CancelRequested);
            upload.Batch.Status = MusicImportBatchStatus.CancelRequested;
            upload.Batch.CancelRequestedAt = upload.ClosedAt;
        }
        await context.SaveChangesAsync(cancellationToken);
        await QueueClosedFilesAsync(upload.Id, cancellationToken);
    }

    private async Task QueueClosedFilesAsync(Guid id, CancellationToken cancellationToken)
    {
        while (true)
        {
            var files = await context.MusicImportUploadFiles.Where(x => x.UploadId == id && x.CleanupQueuedAt == null)
                .Include(x => x.Parts).OrderBy(x => x.Id).Take(100).ToArrayAsync(cancellationToken);
            if (files.Length == 0) break;
            foreach (var file in files)
            {
                QueueParts(file.Parts);
                context.StorageDeletionJobs.Add(new StorageDeletionJob
                {
                    ObjectPath = ImportObjectPath.BuildStaging(file.Id, Path.GetExtension(file.RelativePath)),
                    NextAttemptAt = DateTime.UtcNow + CleanupFence
                });
                file.CleanupQueuedAt = DateTime.UtcNow;
            }
            await context.SaveChangesAsync(cancellationToken);
            // Keep cleanup bounded even for manifests containing many small files.
            context.ChangeTracker.Clear();
        }
    }

    private void QueueParts(IEnumerable<MusicImportUploadPart> parts)
    {
        foreach (var part in parts)
        {
            context.StorageDeletionJobs.Add(new StorageDeletionJob { ObjectPath = part.ObjectPath, NextAttemptAt = DateTime.UtcNow + CleanupFence });
        }
    }

    private MusicImportUploadFileRequest NormalizeFile(MusicImportUploadFileRequest file)
    {
        ArgumentNullException.ThrowIfNull(file);
        var relative = MusicImportPathPolicy.Resolve(Path.Combine(Path.GetTempPath(), "follow-upload-paths"), file.RelativePath, settings.MaximumRelativePathLength).RelativePath;
        if (relative.Split('/', StringSplitOptions.RemoveEmptyEntries).Any(AudioFilePolicy.IsIgnoredSegment))
            throw new DomainValidationException("不支持上传隐藏文件或系统临时文件。");
        var name = relative.Split('/')[^1];
        try
        {
            AudioFilePolicy.ValidateCandidate(name, file.Length, settings.MaximumFileBytes, 512);
        }
        catch (ArgumentOutOfRangeException exception)
        {
            throw new DomainValidationException(exception.Message, exception);
        }
        if (file.LastModifiedMilliseconds < 0) throw new DomainValidationException("文件修改时间无效。");
        return file with { RelativePath = relative };
    }

    private Task<MusicImportFolderUpload> LoadAsync(Guid userId, Guid id, CancellationToken cancellationToken) =>
        LoadOwnedAsync(userId, id, cancellationToken);
    private async Task<MusicImportFolderUpload> LoadOwnedAsync(Guid userId, Guid id, CancellationToken cancellationToken) =>
        await context.MusicImportFolderUploads.Include(x => x.Batch)
            .SingleOrDefaultAsync(x => x.Id == id && x.Batch.RequestedByUserId == userId, cancellationToken)
            ?? throw new DomainNotFoundException("上传任务不存在。");
    private async Task<MusicImportUploadFile> LoadFileAsync(Guid userId, Guid id, Guid fileId, CancellationToken cancellationToken) =>
        await context.MusicImportUploadFiles.Include(x => x.Upload).ThenInclude(x => x.Batch).Include(x => x.Item).Include(x => x.Parts)
            .SingleOrDefaultAsync(x => x.Id == fileId && x.UploadId == id && x.Upload.Batch.RequestedByUserId == userId, cancellationToken)
            ?? throw new DomainNotFoundException("上传文件不存在。");
    private async Task EnsureStillActiveAsync(Guid userId, Guid id, CancellationToken cancellationToken)
    {
        var current = await context.MusicImportFolderUploads.AsNoTracking().Include(x => x.Batch)
            .SingleAsync(x => x.Id == id && x.Batch.RequestedByUserId == userId, cancellationToken);
        EnsureActive(current);
    }
    private async Task TouchAsync(Guid id, CancellationToken cancellationToken)
    {
        var expiry = DateTime.UtcNow + Retention;
        if (context.Database.IsRelational())
            await context.MusicImportFolderUploads.Where(x => x.Id == id && x.ClosedAt == null)
                .ExecuteUpdateAsync(s => s.SetProperty(x => x.ExpiresAt, expiry), cancellationToken);
        else
        {
            var upload = await context.MusicImportFolderUploads.FindAsync([id], cancellationToken);
            if (upload is not null && upload.ClosedAt == null)
            {
                upload.ExpiresAt = expiry;
                await context.SaveChangesAsync(cancellationToken);
            }
        }
    }
    private void EnsureEnabled()
    {
        if (librarySettings?.IsDirectMode == true)
            throw new DomainConflictException("当前为直读音乐目录模式，不支持通过浏览器上传文件夹。");
        if (!settings.BrowserUploadsEnabled || !fingerprint.CanIngest(true))
            throw new DomainConflictException("文件夹上传或音频分析功能尚未就绪。");
    }
    private static void EnsureActive(MusicImportFolderUpload upload)
    {
        if (upload.ClosedAt != null || upload.ExpiresAt <= DateTime.UtcNow || upload.CompletedAt != null ||
            upload.Batch.Status != MusicImportBatchStatus.Analyzing)
            throw new DomainConflictException("上传任务已暂停、取消、完成或过期。");
    }
    private async Task<MusicImportFolderUploadDto> ToDtoAsync(MusicImportFolderUpload upload, CancellationToken cancellationToken)
    {
        var files = context.MusicImportUploadFiles.Where(x => x.UploadId == upload.Id);
        var count = await files.CountAsync(cancellationToken);
        var complete = await files.CountAsync(x => x.CompletedAt != null, cancellationToken);
        var bytes = await context.MusicImportUploadParts.Where(x => x.File.UploadId == upload.Id && x.StoredAt != null)
            .SumAsync(x => x.Length, cancellationToken);
        var status = upload.CompletedAt != null ? "completed" : upload.ClosedAt != null
            ? (upload.ExpiresAt <= upload.ClosedAt ? "expired" : "cancelled") : upload.ExpiresAt <= DateTime.UtcNow ? "expired"
            : upload.Batch.Status is MusicImportBatchStatus.Cancelled or MusicImportBatchStatus.CancelRequested ? "cancelled"
            : upload.Batch.Status is MusicImportBatchStatus.Paused or MusicImportBatchStatus.PauseRequested ? "paused" : "uploading";
        return new(upload.Id, upload.Id, upload.FolderName, upload.ExpectedFileCount, upload.ExpectedBytes,
            count, complete, bytes, ChunkSize, 3, upload.ManifestSealedAt != null, status, upload.ExpiresAt);
    }
    private static MusicImportUploadFileDto ToFileDto(MusicImportUploadFile file) => new(
        file.Id, file.RelativePath, file.Length, file.LastModifiedMilliseconds, file.CompletedAt != null,
        file.Parts.Where(x => x.StoredAt != null).OrderBy(x => x.PartNumber)
            .Select(x => new MusicImportUploadPartDto(x.PartNumber, x.Length, x.Sha256)).ToArray());
}

// Reassembles a file with one rented chunk buffer; never materializes the full file in RAM or on disk.
internal sealed class UploadPartReadStream(IStorageService storage, IReadOnlyList<MusicImportUploadPart> parts, long length) : Stream
{
    private int _next;
    private byte[]? _buffer;
    private MemoryStream? _current;
    private long _position;
    public override bool CanRead => true;
    public override bool CanSeek => false;
    public override bool CanWrite => false;
    public override long Length => length;
    public override long Position { get => _position; set => throw new NotSupportedException(); }
    public override async ValueTask<int> ReadAsync(Memory<byte> destination, CancellationToken cancellationToken = default)
    {
        if (destination.Length == 0) return 0;
        if (_current == null || _current.Position == _current.Length)
        {
            ReleaseBuffer();
            if (_next == parts.Count) return 0;
            var part = parts[_next++];
            _buffer = ArrayPool<byte>.Shared.Rent(checked((int)part.Length));
            _current = new MemoryStream(_buffer, 0, (int)part.Length, writable: true);
            _current.SetLength(0);
            await storage.CopyRangeToAsync(part.ObjectPath, 0, part.Length, _current, cancellationToken);
            if (_current.Length != part.Length || Convert.ToHexStringLower(SHA256.HashData(_buffer.AsSpan(0, (int)part.Length))) != part.Sha256)
                throw new IOException("暂存分片校验失败，请重新上传文件。");
            _current.Position = 0;
        }
        var read = await _current.ReadAsync(destination, cancellationToken);
        _position += read;
        return read;
    }
    public override int Read(byte[] buffer, int offset, int count) => ReadAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();
    public override Task<int> ReadAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken) => ReadAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();
    private void ReleaseBuffer() { _current?.Dispose(); _current = null; if (_buffer != null) ArrayPool<byte>.Shared.Return(_buffer); _buffer = null; }
    protected override void Dispose(bool disposing) { if (disposing) ReleaseBuffer(); base.Dispose(disposing); }
    public override void Flush() { }
    public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
    public override void SetLength(long value) => throw new NotSupportedException();
    public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
}
