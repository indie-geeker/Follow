using System.Security.Cryptography;
using System.Text;
using Follow.Api.Media;
using Follow.Core.Entities;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Microsoft.Extensions.Logging.Abstractions;

namespace Follow.Api.Tests;

public sealed class LocalFileStorageServiceTests : IDisposable
{
    private readonly string _rootDir;
    private readonly LocalFileStorageService _storage;

    public LocalFileStorageServiceTests()
    {
        _rootDir = Path.Combine(
            Path.GetTempPath(),
            $"follow-local-storage-tests-{Guid.NewGuid():N}");
        _storage = new LocalFileStorageService(
            new StorageRuntimeSettings
            {
                Provider = StorageProviderKind.Local,
                LocalRoot = _rootDir
            },
            NullLogger<LocalFileStorageService>.Instance);
    }

    public void Dispose()
    {
        if (Directory.Exists(_rootDir))
        {
            try { Directory.Delete(_rootDir, recursive: true); } catch { /* ignore */ }
        }
    }

    [Fact]
    public async Task UploadGetMetadataCopyRangeAndDelete_RoundTripsCorrectly()
    {
        var payload = Encoding.UTF8.GetBytes("0123456789abcdef-follow-local-storage");
        await using var uploadStream = new MemoryStream(payload);

        var key = await _storage.UploadFileAsync(
            uploadStream,
            "../../cover.jpg",
            "image/jpeg",
            "covers/track-1");

        Assert.StartsWith("covers/track-1/", key, StringComparison.Ordinal);
        Assert.EndsWith("/cover.jpg", key, StringComparison.Ordinal);

        var metadata = await _storage.GetObjectMetadataAsync(key);
        Assert.NotNull(metadata);
        Assert.Equal(payload.Length, metadata.Length);
        Assert.False(string.IsNullOrWhiteSpace(metadata.ETag));

        await using var slice = new MemoryStream();
        await _storage.CopyRangeToAsync(key, offset: 4, length: 12, slice);
        Assert.Equal(payload[4..16], slice.ToArray());

        Assert.True(await _storage.DeleteFileAsync(key));
        Assert.Null(await _storage.GetObjectMetadataAsync(key));
        // Idempotent repeat delete succeeds
        Assert.True(await _storage.DeleteFileAsync(key));
        // Top-level managed directory remains while nested empty dirs are pruned
        Assert.True(Directory.Exists(Path.Combine(_rootDir, "covers")));
        Assert.False(Directory.Exists(Path.Combine(_rootDir, "covers", "track-1")));
    }

    [Fact]
    public async Task WriteObjectAsync_ValidatesManagedImportPathAndSupportsOverwrite()
    {
        var objectPath = ImportObjectPath.BuildStaging(Guid.NewGuid(), ".mp3");
        var firstBytes = Encoding.UTF8.GetBytes("first-payload-bytes");
        var secondBytes = Encoding.UTF8.GetBytes("second-longer-payload-bytes");

        await using (var s1 = new MemoryStream(firstBytes))
        {
            await _storage.WriteObjectAsync(objectPath, s1, firstBytes.Length, "audio/mpeg");
        }

        var meta1 = await _storage.GetObjectMetadataAsync(objectPath);
        Assert.NotNull(meta1);
        Assert.Equal(firstBytes.Length, meta1.Length);

        await using (var s2 = new MemoryStream(secondBytes))
        {
            await _storage.WriteObjectAsync(objectPath, s2, secondBytes.Length, "audio/mpeg");
        }

        var meta2 = await _storage.GetObjectMetadataAsync(objectPath);
        Assert.NotNull(meta2);
        Assert.Equal(secondBytes.Length, meta2.Length);
        Assert.NotEqual(meta1.ETag, meta2.ETag);

        await using var full = new MemoryStream();
        await _storage.CopyRangeToAsync(objectPath, 0, secondBytes.Length, full);
        Assert.Equal(secondBytes, full.ToArray());
    }

    [Theory]
    [InlineData("../escape.mp3")]
    [InlineData("/etc/passwd")]
    [InlineData("covers/../../secret.txt")]
    [InlineData("covers\\evil.jpg")]
    [InlineData("https://example.com/a.mp3")]
    public async Task RejectsPathTraversalAndUntrustedPaths(string badPath)
    {
        Assert.Null(await _storage.GetObjectMetadataAsync(badPath));
        Assert.False(await _storage.DeleteFileAsync(badPath));
        await Assert.ThrowsAsync<ArgumentException>(() =>
            _storage.CopyRangeToAsync(badPath, 0, 1, Stream.Null));
    }

    [Fact]
    public async Task StorageObjectResult_Serves200_206_304_And416AgainstLocalStorage()
    {
        var payload = Enumerable.Range(0, 256).Select(i => (byte)i).ToArray();
        var objectPath = ImportObjectPath.BuildRevision(Guid.NewGuid(), 1, Guid.NewGuid(), ".flac");
        await using (var ms = new MemoryStream(payload))
        {
            await _storage.WriteObjectAsync(objectPath, ms, payload.Length, "audio/flac");
        }

        // 200 OK
        var fullCtx = CreateHttpContext(HttpMethods.Get);
        await new StorageObjectResult(_storage, objectPath, "audio/flac").ExecuteAsync(fullCtx);
        Assert.Equal(StatusCodes.Status200OK, fullCtx.Response.StatusCode);
        Assert.Equal("audio/flac", fullCtx.Response.ContentType);
        Assert.Equal(payload.Length, fullCtx.Response.ContentLength);
        var etag = fullCtx.Response.Headers.ETag.ToString();
        Assert.False(string.IsNullOrWhiteSpace(etag));
        Assert.Equal(payload, ReadResponseBody(fullCtx));

        // 206 Partial Content
        var rangeCtx = CreateHttpContext(HttpMethods.Get);
        rangeCtx.Request.Headers.Range = "bytes=10-19";
        await new StorageObjectResult(_storage, objectPath, "audio/flac").ExecuteAsync(rangeCtx);
        Assert.Equal(StatusCodes.Status206PartialContent, rangeCtx.Response.StatusCode);
        Assert.Equal("bytes 10-19/256", rangeCtx.Response.Headers.ContentRange.ToString());
        Assert.Equal(payload[10..20], ReadResponseBody(rangeCtx));

        // 304 Not Modified
        var cachedCtx = CreateHttpContext(HttpMethods.Get);
        cachedCtx.Request.Headers.IfNoneMatch = etag;
        await new StorageObjectResult(_storage, objectPath, "audio/flac").ExecuteAsync(cachedCtx);
        Assert.Equal(StatusCodes.Status304NotModified, cachedCtx.Response.StatusCode);

        // 416 Range Not Satisfiable
        var badRangeCtx = CreateHttpContext(HttpMethods.Get);
        badRangeCtx.Request.Headers.Range = "bytes=999-1000";
        await new StorageObjectResult(_storage, objectPath, "audio/flac").ExecuteAsync(badRangeCtx);
        Assert.Equal(StatusCodes.Status416RangeNotSatisfiable, badRangeCtx.Response.StatusCode);
    }

    [Fact]
    public async Task StorageDeletionWorker_DeletesLocalObjectsIdempotently()
    {
        await using var context = CreateInMemoryDb();
        var key = await _storage.UploadFileAsync(
            new MemoryStream(Encoding.UTF8.GetBytes("lyrics-body")),
            "song.lrc",
            "text/plain; charset=utf-8",
            "lyrics/track-2");

        var queue = new StorageDeletionQueue(context);
        queue.Enqueue(key);
        await context.SaveChangesAsync();

        await StorageDeletionWorker.ProcessPendingAsync(
            context,
            _storage,
            DateTime.UtcNow,
            NullLogger.Instance);

        var job = await context.StorageDeletionJobs.SingleAsync();
        Assert.NotNull(job.CompletedAt);
        Assert.Null(await _storage.GetObjectMetadataAsync(key));
    }

    [Fact]
    public async Task FolderUploadService_MergesPartsIntoLocalStorageWithValidETag()
    {
        await using var context = CreateInMemoryDb();
        var userId = Guid.NewGuid();
        var settings = new MusicImportRuntimeSettings { BrowserUploadsEnabled = true };
        var capability = new AudioFingerprintCapabilityState();
        capability.Update(new Core.Models.AudioFingerprintCapability(true, "1.6.1", 2, null, null));
        var service = new MusicImportFolderUploadService(
            context,
            settings,
            _storage,
            capability,
            new MusicImportUploadGate());

        var payload = Encoding.UTF8.GetBytes("local-storage-folder-upload-test-payload");
        var upload = await service.CreateAsync(userId, new CreateMusicImportFolderUploadRequest(
            "req-local-1", "Album", 1, payload.Length));
        await service.RegisterFilesAsync(userId, upload.Id, new RegisterMusicImportUploadFilesRequest(
        [
            new MusicImportUploadFileRequest("Album/01.mp3", payload.Length, 1_700_000_000_000)
        ]));
        await service.SealManifestAsync(userId, upload.Id);

        var filePage = await service.GetFilesAsync(userId, upload.Id);
        var fileId = filePage.Files.Single().Id;
        var sha = Convert.ToHexStringLower(SHA256.HashData(payload));
        await service.PutPartAsync(userId, upload.Id, fileId, 0, payload.Length, sha, new MemoryStream(payload));
        var completed = await service.CompleteFileAsync(userId, upload.Id, fileId);

        Assert.True(completed.Completed);
        var item = await context.MusicImportItems.SingleAsync();
        Assert.False(string.IsNullOrWhiteSpace(item.SourceETag));
        var meta = await _storage.GetObjectMetadataAsync(item.SourceReference!);
        Assert.NotNull(meta);
        Assert.Equal(payload.Length, meta.Length);
    }

    [Fact]
    public async Task RejectsSymlinkFilesInsideLocalStorageRoot()
    {
        if (OperatingSystem.IsWindows()) return;

        var outsideFile = Path.Combine(Path.GetTempPath(), $"follow-outside-{Guid.NewGuid():N}.txt");
        await File.WriteAllTextAsync(outsideFile, "secret");
        try
        {
            var coversDir = Path.Combine(_rootDir, "covers", "sym");
            Directory.CreateDirectory(coversDir);
            var linkPath = Path.Combine(coversDir, "cover.jpg");
            File.CreateSymbolicLink(linkPath, outsideFile);

            await Assert.ThrowsAsync<InvalidOperationException>(() =>
                _storage.GetObjectMetadataAsync("covers/sym/cover.jpg"));
            await Assert.ThrowsAsync<InvalidOperationException>(() =>
                _storage.CopyRangeToAsync("covers/sym/cover.jpg", 0, 1, Stream.Null));
            Assert.False(await _storage.DeleteFileAsync("covers/sym/cover.jpg"));
            Assert.True(File.Exists(outsideFile));
        }
        finally
        {
            if (File.Exists(outsideFile)) File.Delete(outsideFile);
        }
    }

    private static DefaultHttpContext CreateHttpContext(string method)
    {
        var context = new DefaultHttpContext();
        context.Request.Method = method;
        context.Response.Body = new MemoryStream();
        return context;
    }

    private static byte[] ReadResponseBody(HttpContext context)
    {
        context.Response.Body.Position = 0;
        using var copy = new MemoryStream();
        context.Response.Body.CopyTo(copy);
        return copy.ToArray();
    }

    private static FollowDbContext CreateInMemoryDb()
    {
        var options = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase($"local-storage-tests-{Guid.NewGuid():N}")
            .ConfigureWarnings(w => w.Ignore(InMemoryEventId.TransactionIgnoredWarning))
            .Options;
        return new FollowDbContext(options);
    }
}
