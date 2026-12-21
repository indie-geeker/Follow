using System.Security.Cryptography;
using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;

namespace Follow.Api.Tests;

public class MusicImportFolderUploadTests
{
    [Fact]
    public async Task Upload_ResumesFromDurablePartsAndCompletesOneFolderBatchWithoutMount()
    {
        var options = Options(); var storage = new FolderUploadStorage(); var user = Guid.NewGuid();
        await using var context = new FollowDbContext(options);
        var service = Service(context, storage);
        var request = new CreateMusicImportFolderUploadRequest("folder-one", " 音乐 ", 2, 7);
        var upload = await service.CreateAsync(user, request);
        Assert.Equal(" 音乐 ", upload.FolderName);
        Assert.Equal(upload.Id, (await service.CreateAsync(user, request)).Id);
        var manifest = new RegisterMusicImportUploadFilesRequest([new(" 音乐 /A/song.mp3", 3, 1), new(" 音乐 /B/song.mp3", 4, 2)]);
        await service.RegisterFilesAsync(user, upload.Id, manifest);
        await service.RegisterFilesAsync(user, upload.Id, manifest);
        Assert.Equal(2, await context.MusicImportItems.CountAsync());
        await service.SealManifestAsync(user, upload.Id);
        var files = (await service.GetFilesAsync(user, upload.Id)).Files;
        var first = files[0]; var second = files[1];
        await service.PutPartAsync(user, upload.Id, first.Id, 0, 3, Hash([1, 2, 3]), new MemoryStream([1, 2, 3]));
        await using var resumedContext = new FollowDbContext(options);
        var resumed = Service(resumedContext, storage);
        Assert.Equal(3, (await resumed.GetAsync(user, upload.Id)).UploadedBytes);
        Assert.Single((await resumed.GetFileAsync(user, upload.Id, first.Id)).Parts);
        await resumed.PutPartAsync(user, upload.Id, first.Id, 0, 3, Hash([1, 2, 3]), new MemoryStream([1, 2, 3]));
        Assert.Equal(1, storage.Writes);
        Assert.True((await resumed.CompleteFileAsync(user, upload.Id, first.Id)).Completed);
        Assert.True((await resumed.CompleteFileAsync(user, upload.Id, first.Id)).Completed);
        await Assert.ThrowsAnyAsync<InvalidOperationException>(() => resumed.CompleteAsync(user, upload.Id));
        await resumed.PutPartAsync(user, upload.Id, second.Id, 0, 4, Hash([4, 5, 6, 7]), new MemoryStream([4, 5, 6, 7]));
        await resumed.CompleteFileAsync(user, upload.Id, second.Id);
        var complete = await resumed.CompleteAsync(user, upload.Id);
        Assert.Equal("completed", complete.Status);
        Assert.Equal(7, complete.UploadedBytes);
        Assert.Equal(2, complete.CompletedFileCount);
        Assert.Equal(upload.Id, (await resumed.CompleteAsync(user, upload.Id)).Id);
        Assert.Equal([1, 2, 3], storage.Objects[ImportObjectPath.BuildStaging(first.Id, ".mp3")]);
        Assert.Equal([4, 5, 6, 7], storage.Objects[ImportObjectPath.BuildStaging(second.Id, ".mp3")]);
        Assert.Equal(2, await resumedContext.StorageDeletionJobs.CountAsync());
        Assert.Empty(await resumedContext.Tracks.ToListAsync());
    }

    [Fact]
    public async Task Upload_RejectsBadChecksumChangedFilesPathsAndAnotherAdministrator()
    {
        await using var context = new FollowDbContext(Options()); var storage = new FolderUploadStorage();
        var service = Service(context, storage); var user = Guid.NewGuid();
        var upload = await service.CreateAsync(user, new("validation", "音乐", 1, 3));
        await Assert.ThrowsAnyAsync<ArgumentException>(() => service.RegisterFilesAsync(user, upload.Id, new([new("../bad.mp3", 3, 1)])));
        await Assert.ThrowsAnyAsync<ArgumentException>(() => service.RegisterFilesAsync(user, upload.Id, new([new("notes.txt", 3, 1)])));
        await service.RegisterFilesAsync(user, upload.Id, new([new("音乐/song.mp3", 3, 1)]));
        await Assert.ThrowsAnyAsync<InvalidOperationException>(() => service.RegisterFilesAsync(user, upload.Id, new([new("音乐/song.mp3", 3, 2)])));
        await service.SealManifestAsync(user, upload.Id);
        var file = (await service.GetFilesAsync(user, upload.Id)).Files.Single();
        await Assert.ThrowsAnyAsync<KeyNotFoundException>(() => service.GetFileAsync(Guid.NewGuid(), upload.Id, file.Id));
        await Assert.ThrowsAnyAsync<ArgumentException>(() => service.PutPartAsync(user, upload.Id, file.Id, 0, 3, Hash([4, 5, 6]), new MemoryStream([1, 2, 3])));
        Assert.Empty(storage.Objects);
        await service.PutPartAsync(user, upload.Id, file.Id, 0, 3, Hash([1, 2, 3]), new MemoryStream([1, 2, 3]));
        await Assert.ThrowsAnyAsync<InvalidOperationException>(() => service.PutPartAsync(user, upload.Id, file.Id, 0, 3, Hash([4, 5, 6]), new MemoryStream([4, 5, 6])));
        storage.Objects[(await context.MusicImportUploadParts.SingleAsync()).ObjectPath] = [9, 9, 9];
        await Assert.ThrowsAsync<IOException>(() => service.CompleteFileAsync(user, upload.Id, file.Id));
        Assert.Null((await context.MusicImportUploadFiles.SingleAsync()).CompletedAt);
    }

    [Fact]
    public async Task Worker_WaitsForManifestAndDoesNotAnalyzeIncompleteUploads()
    {
        var database = Guid.NewGuid().ToString(); var storage = new FolderUploadStorage(); var user = Guid.NewGuid();
        var services = new ServiceCollection().AddDbContext<FollowDbContext>(o => o.UseInMemoryDatabase(database))
            .AddSingleton<IStorageService>(storage).BuildServiceProvider();
        await using var provider = services;
        await using var scope = provider.CreateAsyncScope();
        var context = scope.ServiceProvider.GetRequiredService<FollowDbContext>();
        var service = Service(context, storage);
        var upload = await service.CreateAsync(user, new("worker", "音乐", 1, 3));
        var worker = new MusicImportWorker(provider.GetRequiredService<IServiceScopeFactory>(), Settings(), NullLogger<MusicImportWorker>.Instance);
        Assert.False(await worker.RunIterationAsync());
        await service.RegisterFilesAsync(user, upload.Id, new([new("音乐/song.mp3", 3, 1)]));
        await service.SealManifestAsync(user, upload.Id);
        Assert.False(await worker.RunIterationAsync());
        Assert.Equal(MusicImportItemStage.Uploading, (await context.MusicImportItems.SingleAsync()).Stage);
        Assert.Equal(MusicImportBatchStatus.Analyzing, (await context.MusicImportBatches.SingleAsync()).Status);
    }

    [Fact]
    public async Task InterruptedWrite_HasDurableKeyAndCanRetryThenCancelAndCleanUp()
    {
        await using var context = new FollowDbContext(Options()); var storage = new FolderUploadStorage(); var user = Guid.NewGuid();
        var service = Service(context, storage);
        var upload = await service.CreateAsync(user, new("interrupted", "音乐", 1, 3));
        await service.RegisterFilesAsync(user, upload.Id, new([new("音乐/song.mp3", 3, 1)])); await service.SealManifestAsync(user, upload.Id);
        var file = (await service.GetFilesAsync(user, upload.Id)).Files.Single();
        storage.FailNextWrite = true;
        await Assert.ThrowsAsync<IOException>(() => service.PutPartAsync(user, upload.Id, file.Id, 0, 3, Hash([1, 2, 3]), new MemoryStream([1, 2, 3])));
        Assert.Null((await context.MusicImportUploadParts.SingleAsync()).StoredAt);
        await service.PutPartAsync(user, upload.Id, file.Id, 0, 3, Hash([1, 2, 3]), new MemoryStream([1, 2, 3]));
        var cancelled = await service.CancelAsync(user, upload.Id);
        Assert.Equal("cancelled", cancelled.Status);
        await Assert.ThrowsAnyAsync<InvalidOperationException>(() => service.PutPartAsync(user, upload.Id, file.Id, 0, 3, Hash([1, 2, 3]), new MemoryStream([1, 2, 3])));
        await StorageDeletionWorker.ProcessPendingAsync(context, storage, DateTime.UtcNow.AddHours(1), NullLogger.Instance);
        Assert.Empty(storage.Objects);
        Assert.All(await context.StorageDeletionJobs.ToListAsync(), job => Assert.NotNull(job.CompletedAt));
    }

    [Fact]
    public async Task Expiration_ClosesIncompleteTaskWhileThirtyGiBMetadataNeedsNoPayload()
    {
        await using var context = new FollowDbContext(Options()); var service = Service(context, new FolderUploadStorage());
        var user = Guid.NewGuid(); var upload = await service.CreateAsync(user, new("large-metadata", "音乐", 1000, 30L * 1024 * 1024 * 1024));
        Assert.Equal(30L * 1024 * 1024 * 1024, upload.TotalBytes);
        Assert.Empty(await context.MusicImportUploadParts.ToListAsync());
        (await context.MusicImportFolderUploads.SingleAsync()).ExpiresAt = DateTime.UtcNow.AddDays(-1);
        await context.SaveChangesAsync();
        Assert.Equal(1, await service.CleanupExpiredAsync());
        Assert.Equal("expired", (await service.GetAsync(user, upload.Id)).Status);
        Assert.Equal(MusicImportBatchStatus.CancelRequested, (await context.MusicImportBatches.SingleAsync()).Status);
        Assert.Equal(0, await service.CleanupExpiredAsync());
    }

    [Fact]
    public async Task CompleteFile_ReleasesCompletionLeaseWhenFinalSaveFails()
    {
        var options = Options();
        await using var context = new FailCompleteFileSaveContext(options);
        var storage = new FolderUploadStorage();
        var service = Service(context, storage);
        var user = Guid.NewGuid();
        var upload = await service.CreateAsync(user, new("lease-release", "音乐", 1, 3));
        await service.RegisterFilesAsync(user, upload.Id, new([new("音乐/song.mp3", 3, 1)]));
        await service.SealManifestAsync(user, upload.Id);
        var file = (await service.GetFilesAsync(user, upload.Id)).Files.Single();
        await service.PutPartAsync(user, upload.Id, file.Id, 0, 3, Hash([1, 2, 3]), new MemoryStream([1, 2, 3]));

        context.FailCompletionCommitOnce = true;
        await Assert.ThrowsAsync<DbUpdateException>(() => service.CompleteFileAsync(user, upload.Id, file.Id));

        // Merged staging object written before the failed commit must be compensated immediately.
        Assert.DoesNotContain(ImportObjectPath.BuildStaging(file.Id, ".mp3"), storage.Objects.Keys);

        await using var verifyContext = new FollowDbContext(options);
        var persisted = await verifyContext.MusicImportUploadFiles.SingleAsync(x => x.Id == file.Id);
        Assert.Null(persisted.CompletedAt);
        Assert.Null(persisted.CompletionLeaseUntil);

        // Retry immediately succeeds because the lease was released
        var completed = await service.CompleteFileAsync(user, upload.Id, file.Id);
        Assert.True(completed.Completed);
    }

    internal static DbContextOptions<FollowDbContext> Options() => new DbContextOptionsBuilder<FollowDbContext>().UseInMemoryDatabase(Guid.NewGuid().ToString()).Options;
    internal static MusicImportRuntimeSettings Settings() => new() { BrowserUploadsEnabled = true };
    internal static MusicImportFolderUploadService Service(FollowDbContext context, IStorageService storage, MusicImportUploadGate? gate = null)
    {
        var fingerprint = new AudioFingerprintCapabilityState(); fingerprint.Update(new(true, "1.6.1", 2, null, null));
        return new(context, Settings(), storage, fingerprint, gate ?? new MusicImportUploadGate());
    }
    internal static string Hash(byte[] data) => Convert.ToHexStringLower(SHA256.HashData(data));
}

internal sealed class FolderUploadStorage : IStorageService
{
    public Dictionary<string, byte[]> Objects { get; } = [];
    public int Writes { get; private set; }
    public bool FailNextWrite { get; set; }
    public async Task WriteObjectAsync(string objectPath, Stream source, long length, string contentType, CancellationToken cancellationToken = default)
    {
        // These tests use only a few bytes of payload. Large-file coverage uses metadata, not allocations.
        Assert.InRange(length, 1, 1024);
        using var output = new MemoryStream(); await source.CopyToAsync(output, cancellationToken);
        Assert.Equal(length, output.Length); Objects[objectPath] = output.ToArray(); Writes++;
        if (FailNextWrite) { FailNextWrite = false; throw new IOException("interrupted object write"); }
    }
    public Task<StorageObjectMetadata?> GetObjectMetadataAsync(string path, CancellationToken cancellationToken = default) =>
        Task.FromResult<StorageObjectMetadata?>(Objects.TryGetValue(path, out var bytes) ? new(bytes.Length, "audio/mpeg", "etag") : null);
    public async Task CopyRangeToAsync(string path, long offset, long length, Stream destination, CancellationToken cancellationToken = default) =>
        await destination.WriteAsync(Objects[path].AsMemory((int)offset, (int)length), cancellationToken);
    public Task<bool> DeleteFileAsync(string path) { Objects.Remove(path); return Task.FromResult(true); }
    public Task<string> UploadFileAsync(Stream stream, string name, string contentType, string? folder = null) => throw new NotSupportedException();
}

internal sealed class FailCompleteFileSaveContext(DbContextOptions<FollowDbContext> options) : FollowDbContext(options)
{
    public bool FailCompletionCommitOnce { get; set; }

    public override Task<int> SaveChangesAsync(CancellationToken cancellationToken = default)
    {
        if (FailCompletionCommitOnce &&
            ChangeTracker.Entries<MusicImportUploadFile>().Any(entry =>
                entry.State == EntityState.Modified && entry.Entity.CompletedAt != null))
        {
            FailCompletionCommitOnce = false;
            throw new DbUpdateException("simulated completion commit failure");
        }
        return base.SaveChangesAsync(cancellationToken);
    }
}
