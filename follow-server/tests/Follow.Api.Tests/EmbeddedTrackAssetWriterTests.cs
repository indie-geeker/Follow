using System.Text;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Services;

namespace Follow.Api.Tests;

public sealed class EmbeddedTrackAssetWriterTests
{
    [Fact]
    public async Task WriteAsync_PersistsManagedCoverAndLyrics()
    {
        var storage = new RecordingAssetStorage();
        var writer = new EmbeddedTrackAssetWriter(storage);
        var trackId = Guid.NewGuid();

        var result = await writer.WriteAsync(
            trackId,
            [0xFF, 0xD8, 0xFF, 0xE0],
            "image/jpeg",
            "[00:01.20]line");

        var coverUrl = Assert.IsType<string>(result.CoverUrl);
        var lyricsUrl = Assert.IsType<string>(result.LyricsUrl);
        Assert.Equal($"covers/{trackId}/cover.jpg", coverUrl);
        Assert.Equal($"lyrics/{trackId}/lyrics.lrc", lyricsUrl);
        Assert.Equal([coverUrl, lyricsUrl], result.NewObjectPaths);
        Assert.Equal(
            [
                ($"covers/{trackId}", "cover.jpg", "image/jpeg"),
                ($"lyrics/{trackId}", "lyrics.lrc", "text/plain; charset=utf-8")
            ],
            storage.Uploads.Select(upload =>
                (upload.Folder, upload.FileName, upload.ContentType)));
    }

    [Fact]
    public async Task WriteAsync_PreservesEnhancedLrcContent()
    {
        const string enhancedLyrics =
            "[00:12.00]<00:12.00>我<00:12.30>爱<00:12.550>你";
        var storage = new RecordingAssetStorage();
        var writer = new EmbeddedTrackAssetWriter(storage);
        var trackId = Guid.NewGuid();

        var result = await writer.WriteAsync(
            trackId,
            null,
            null,
            enhancedLyrics);

        Assert.Equal($"lyrics/{trackId}/lyrics.lrc", result.LyricsUrl);
        var upload = Assert.Single(storage.Uploads);
        Assert.Equal($"lyrics/{trackId}", upload.Folder);
        Assert.Equal("lyrics.lrc", upload.FileName);
        Assert.Equal("text/plain; charset=utf-8", upload.ContentType);
        Assert.Equal(enhancedLyrics, Encoding.UTF8.GetString(upload.Content));
    }

    [Fact]
    public async Task WriteAsync_RejectsUnsupportedCoverBeforeWritingLyrics()
    {
        var storage = new RecordingAssetStorage();
        var writer = new EmbeddedTrackAssetWriter(storage);

        await Assert.ThrowsAsync<ArgumentException>(() => writer.WriteAsync(
            Guid.NewGuid(),
            [1],
            "image/gif",
            "[00:01.20]line"));

        Assert.Empty(storage.Uploads);
    }

    [Theory]
    [InlineData(true, false)]
    [InlineData(false, true)]
    public async Task WriteAsync_WritesOnlyRequestedAssets(bool cover, bool lyrics)
    {
        var storage = new RecordingAssetStorage();
        var writer = new EmbeddedTrackAssetWriter(storage);

        var result = await writer.WriteAsync(
            Guid.NewGuid(),
            cover ? [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] : null,
            cover ? "image/png" : null,
            lyrics ? "[00:01.20]line" : null);

        Assert.Single(storage.Uploads);
        Assert.Equal(cover, result.CoverUrl != null);
        Assert.Equal(lyrics, result.LyricsUrl != null);
        Assert.Single(result.NewObjectPaths);
    }

    [Fact]
    public async Task WriteAsync_CompensatesCoverWhenLyricsWriteFails()
    {
        var storage = new RecordingAssetStorage { FailUploadNumber = 2 };
        var writer = new EmbeddedTrackAssetWriter(storage);
        var trackId = Guid.NewGuid();

        await Assert.ThrowsAsync<IOException>(() => writer.WriteAsync(
            trackId,
            [0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50],
            "image/webp",
            "[00:01.20]line"));

        Assert.Equal([$"covers/{trackId}/cover.webp"], storage.Deletes);
    }

    private sealed class RecordingAssetStorage : IStorageService
    {
        public List<(string Folder, string FileName, string ContentType, byte[] Content)> Uploads { get; } = [];
        public List<string> Deletes { get; } = [];
        public int? FailUploadNumber { get; init; }

        public Task<string> UploadFileAsync(
            Stream fileStream,
            string fileName,
            string contentType,
            string? folder = null)
        {
            using var buffer = new MemoryStream();
            fileStream.CopyTo(buffer);
            Uploads.Add((folder!, fileName, contentType, buffer.ToArray()));
            if (Uploads.Count == FailUploadNumber)
                throw new IOException("simulated upload failure");
            return Task.FromResult($"{folder}/{fileName}");
        }

        public Task<bool> DeleteFileAsync(string filePath)
        {
            Deletes.Add(filePath);
            return Task.FromResult(true);
        }

        public Task WriteObjectAsync(string objectPath, Stream source, long length, string contentType, CancellationToken cancellationToken = default) => throw new NotSupportedException();
        public Task<StorageObjectMetadata?> GetObjectMetadataAsync(string filePath, CancellationToken cancellationToken = default) => throw new NotSupportedException();
        public Task CopyRangeToAsync(string filePath, long offset, long length, Stream destination, CancellationToken cancellationToken = default) => throw new NotSupportedException();
    }
}
