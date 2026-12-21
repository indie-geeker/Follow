using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Core.Models;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Services;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace Follow.Api.Tests;

public class MusicImportBrowserUploadTests
{
    [Fact]
    public async Task Upload_StagesOneItemAndQueuesAnalysisWithoutCreatingTrack()
    {
        await using var context = MusicImportScannerTests.CreateContext();
        var storage = new BrowserUploadStorage();
        var service = new MusicImportService(
            context,
            BrowserUploadSettings(),
            storage);
        var userId = Guid.NewGuid();

        var accepted = await service.CreateBrowserUploadAsync(
            userId,
            new BrowserMusicImportUpload(
                new MemoryStream([1, 2, 3]),
                "source.FLAC",
                "audio/flac",
                3,
                "browser-request"));

        var batch = await context.MusicImportBatches.SingleAsync();
        var item = await context.MusicImportItems.SingleAsync();
        Assert.Equal(batch.Id, accepted.BatchId);
        Assert.Equal(item.Id, accepted.ItemId);
        Assert.Equal(MusicImportSourceKind.BrowserStaging, batch.SourceKind);
        Assert.Equal(MusicImportBatchStatus.Analyzing, batch.Status);
        Assert.Equal(MusicImportSourceKind.BrowserStaging, item.SourceKind);
        var sourceReference = Assert.IsType<string>(item.SourceReference);
        Assert.Equal(ImportObjectPath.BuildStaging(item.Id, ".flac"), sourceReference);
        Assert.Equal(sourceReference, item.StagingObjectPath);
        Assert.Equal("etag-written", item.SourceETag);
        Assert.Empty(await context.Tracks.ToListAsync());
        Assert.Equal([sourceReference], storage.WrittenPaths);
    }

    [Theory]
    [InlineData("notes.txt", 3)]
    [InlineData("empty.mp3", 0)]
    [InlineData("large.mp3", 1025)]
    public async Task Upload_RejectsInvalidCandidateBeforeStorage(string fileName, long length)
    {
        await using var context = MusicImportScannerTests.CreateContext();
        var storage = new BrowserUploadStorage();
        var service = new MusicImportService(
            context,
            BrowserUploadSettings(),
            storage);

        await Assert.ThrowsAnyAsync<ArgumentException>(() => service.CreateBrowserUploadAsync(
            Guid.NewGuid(),
            new BrowserMusicImportUpload(
                new MemoryStream(new byte[Math.Min(length, 1025)]),
                fileName,
                "application/octet-stream",
                length,
                "invalid")));

        Assert.Empty(storage.WrittenPaths);
        Assert.Empty(await context.MusicImportBatches.ToListAsync());
    }

    [Fact]
    public async Task Upload_CleansPartialObjectOnCancellationOrDatabaseFailure()
    {
        var storage = new BrowserUploadStorage { ThrowAfterWrite = new OperationCanceledException() };
        await using (var context = MusicImportScannerTests.CreateContext())
        {
            var service = new MusicImportService(
                context,
                BrowserUploadSettings(),
                storage);
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => service.CreateBrowserUploadAsync(
                Guid.NewGuid(),
                new BrowserMusicImportUpload(
                    new MemoryStream([1]), "cancel.mp3", "audio/mpeg", 1, "cancel")));
        }
        Assert.Equal(storage.WrittenPaths, storage.DeletedPaths);

        storage = new BrowserUploadStorage();
        var options = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options;
        await using (var context = new RejectBrowserUploadSaveContext(options))
        {
            var service = new MusicImportService(
                context,
                BrowserUploadSettings(),
                storage);
            await Assert.ThrowsAsync<DbUpdateException>(() => service.CreateBrowserUploadAsync(
                Guid.NewGuid(),
                new BrowserMusicImportUpload(
                    new MemoryStream([1]), "db.mp3", "audio/mpeg", 1, "db")));
        }
        Assert.Equal(storage.WrittenPaths, storage.DeletedPaths);
    }

    [Fact]
    public async Task Upload_RejectsWhenBrowserUploadsDisabledEvenIfDirectoryImportEnabled()
    {
        await using var context = MusicImportScannerTests.CreateContext();
        var storage = new BrowserUploadStorage();
        var service = new MusicImportService(
            context,
            new MusicImportRuntimeSettings
            {
                Enabled = true,
                BrowserUploadsEnabled = false,
                SourceRoot = "/unused",
                MaximumFileBytes = 1024
            },
            storage);

        await Assert.ThrowsAnyAsync<InvalidOperationException>(() => service.CreateBrowserUploadAsync(
            Guid.NewGuid(),
            new BrowserMusicImportUpload(
                new MemoryStream([1, 2, 3]),
                "disabled.mp3",
                "audio/mpeg",
                3,
                "disabled-browser-upload")));

        Assert.Empty(storage.WrittenPaths);
        Assert.Empty(await context.MusicImportBatches.ToListAsync());
    }

    [Fact]
    public async Task Upload_ConcurrentUniqueViolationCompensatesLoserObjectAndReturnsExistingBatch()
    {
        var options = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options;
        await using var context = new RaceOnBrowserUploadSaveContext(options);
        var storage = new BrowserUploadStorage();
        var service = new MusicImportService(
            context,
            BrowserUploadSettings(),
            storage);
        var userId = Guid.NewGuid();
        context.RaceNextSave = true;

        var accepted = await service.CreateBrowserUploadAsync(
            userId,
            new BrowserMusicImportUpload(
                new MemoryStream([1, 2, 3]),
                "race.mp3",
                "audio/mpeg",
                3,
                "concurrent-browser-request"));

        Assert.Equal(context.WinningBatchId, accepted.BatchId);
        Assert.Equal(context.WinningItemId, accepted.ItemId);
        Assert.Equal(storage.WrittenPaths, storage.DeletedPaths);
        await using var verify = new FollowDbContext(options);
        Assert.Single(await verify.MusicImportBatches.ToListAsync());
        Assert.Single(await verify.MusicImportItems.ToListAsync());
    }

    [Fact]
    public async Task Upload_EnqueuesDurableDeletionJobWhenImmediateCompensationFails()
    {
        var storage = new BrowserUploadStorage { DeleteSucceeds = false };
        var options = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options;
        await using var context = new RejectBrowserUploadSaveContext(options);
        var service = new MusicImportService(
            context,
            BrowserUploadSettings(),
            storage);

        await Assert.ThrowsAsync<DbUpdateException>(() => service.CreateBrowserUploadAsync(
            Guid.NewGuid(),
            new BrowserMusicImportUpload(
                new MemoryStream([1, 2, 3]),
                "queued.mp3",
                "audio/mpeg",
                3,
                "queued-compensation")));

        var writtenPath = Assert.Single(storage.WrittenPaths);
        var job = await context.StorageDeletionJobs.SingleAsync();
        Assert.Equal(writtenPath, job.ObjectPath);
    }

    private static MusicImportRuntimeSettings BrowserUploadSettings() => new()
    {
        Enabled = true,
        BrowserUploadsEnabled = true,
        SourceRoot = "/unused",
        ScanBatchSize = 2,
        MaximumFileBytes = 1024
    };
}

internal sealed class BrowserUploadStorage : IStorageService
{
    public Exception? ThrowAfterWrite { get; init; }
    public bool DeleteSucceeds { get; init; } = true;
    public List<string> WrittenPaths { get; } = [];
    public List<string> DeletedPaths { get; } = [];
    public Dictionary<string, long> Lengths { get; } = [];

    public async Task WriteObjectAsync(string objectPath, Stream source, long length, string contentType, CancellationToken cancellationToken = default)
    {
        WrittenPaths.Add(objectPath);
        Lengths[objectPath] = length;
        var buffer = new byte[checked((int)length)];
        await source.ReadExactlyAsync(buffer, cancellationToken);
        if (ThrowAfterWrite != null) throw ThrowAfterWrite;
    }

    public Task<StorageObjectMetadata?> GetObjectMetadataAsync(string filePath, CancellationToken cancellationToken = default) =>
        Task.FromResult<StorageObjectMetadata?>(Lengths.TryGetValue(filePath, out var length)
            ? new(Length: length, ContentType: "audio/mpeg", ETag: "etag-written")
            : null);

    public Task<bool> DeleteFileAsync(string filePath)
    {
        DeletedPaths.Add(filePath);
        return Task.FromResult(DeleteSucceeds);
    }

    public Task<string> UploadFileAsync(Stream fileStream, string fileName, string contentType, string? folder = null) => throw new NotSupportedException();
    public Task CopyRangeToAsync(string filePath, long offset, long length, Stream destination, CancellationToken cancellationToken = default) => throw new NotSupportedException();
}

internal sealed class RejectBrowserUploadSaveContext : FollowDbContext
{
    public RejectBrowserUploadSaveContext(DbContextOptions<FollowDbContext> options) : base(options) { }

    public override Task<int> SaveChangesAsync(CancellationToken cancellationToken = default) =>
        ChangeTracker.Entries<MusicImportItem>().Any(entry => entry.State == EntityState.Added)
            ? throw new DbUpdateException("simulated browser upload commit failure")
            : base.SaveChangesAsync(cancellationToken);
}

internal sealed class RaceOnBrowserUploadSaveContext : FollowDbContext
{
    private readonly DbContextOptions<FollowDbContext> _options;

    public RaceOnBrowserUploadSaveContext(DbContextOptions<FollowDbContext> options) : base(options)
    {
        _options = options;
    }

    public bool RaceNextSave { get; set; }
    public Guid WinningBatchId { get; private set; }
    public Guid WinningItemId { get; private set; }

    public override async Task<int> SaveChangesAsync(CancellationToken cancellationToken = default)
    {
        var attemptedBatch = ChangeTracker.Entries<MusicImportBatch>()
            .SingleOrDefault(entry => entry.State == EntityState.Added)?.Entity;
        var attemptedItem = ChangeTracker.Entries<MusicImportItem>()
            .SingleOrDefault(entry => entry.State == EntityState.Added)?.Entity;
        if (!RaceNextSave || attemptedBatch == null || attemptedItem == null)
            return await base.SaveChangesAsync(cancellationToken);

        RaceNextSave = false;
        var winnerBatch = new MusicImportBatch
        {
            SourceKind = MusicImportSourceKind.BrowserStaging,
            RequestedByUserId = attemptedBatch.RequestedByUserId,
            ClientRequestId = attemptedBatch.ClientRequestId,
            RelativeDirectory = string.Empty,
            AutoStart = true,
            Status = MusicImportBatchStatus.Analyzing,
            DiscoveredFileCount = 1,
            TotalBytes = attemptedItem.SizeBytes
        };
        var winnerItem = new MusicImportItem
        {
            Batch = winnerBatch,
            BatchId = winnerBatch.Id,
            SourceKind = MusicImportSourceKind.BrowserStaging,
            SourceReference = ImportObjectPath.BuildStaging(Guid.NewGuid(), attemptedItem.Extension),
            StagingObjectPath = ImportObjectPath.BuildStaging(Guid.NewGuid(), attemptedItem.Extension),
            SourceETag = "etag-winner",
            RelativePath = $"browser/{Guid.NewGuid():N}/{attemptedItem.OriginalFileName}",
            OriginalFileName = attemptedItem.OriginalFileName,
            Extension = attemptedItem.Extension,
            SizeBytes = attemptedItem.SizeBytes,
            Status = MusicImportItemStatus.Pending,
            Stage = MusicImportItemStage.None
        };
        WinningBatchId = winnerBatch.Id;
        WinningItemId = winnerItem.Id;
        await using (var peer = new FollowDbContext(_options))
        {
            peer.AddRange(winnerBatch, winnerItem);
            await peer.SaveChangesAsync(cancellationToken);
        }

        throw new DbUpdateException(
            "Forced concurrent unique conflict.",
            new PostgresException(
                "duplicate key",
                "ERROR",
                "ERROR",
                PostgresErrorCodes.UniqueViolation,
                constraintName: MusicImportService.BatchRequestUniqueConstraintName));
    }
}
