using Follow.Api.Media;
using Follow.Core.Exceptions;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.HttpResults;

namespace Follow.Api.Tests;

public sealed class CoverUploadHelperTests
{
    public static TheoryData<string, byte[], string> ValidImages => new()
    {
        { "cover.jpg", [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10], "image/jpeg" },
        { "cover.jpeg", [0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x10], "image/jpeg" },
        { "cover.png", [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00], "image/png" },
        { "cover.gif", "GIF89a\0\0"u8.ToArray(), "image/gif" },
        { "cover.gif", "GIF87a\0\0"u8.ToArray(), "image/gif" },
        { "cover.webp", [0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50, 0x56], "image/webp" }
    };

    [Theory]
    [MemberData(nameof(ValidImages))]
    public async Task HandleUploadAsync_AcceptsValidMagicBytesAndUsesCanonicalContentType(
        string fileName,
        byte[] payload,
        string expectedContentType)
    {
        var file = CreateFormFile(fileName, payload, "text/html");
        string? observedContentType = null;
        byte[]? observedBytes = null;

        var result = await CoverUploadHelper.HandleUploadAsync(
            file,
            async (stream, _, contentType) =>
            {
                observedContentType = contentType;
                using var copy = new MemoryStream();
                await stream.CopyToAsync(copy);
                observedBytes = copy.ToArray();
                return "covers/test/" + fileName;
            });

        var statusCodeResult = Assert.IsAssignableFrom<IStatusCodeHttpResult>(result);
        Assert.Equal(StatusCodes.Status200OK, statusCodeResult.StatusCode);
        Assert.Equal(expectedContentType, observedContentType);
        Assert.Equal(payload, observedBytes);
    }

    [Fact]
    public async Task HandleUploadAsync_RejectsSpoofedContentAndMismatchedExtension()
    {
        var htmlAsJpg = CreateFormFile("evil.jpg", "<html><script>alert(1)</script></html>"u8.ToArray());
        var pngAsJpg = CreateFormFile("wrong.jpg", [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
        var called = false;

        var first = await CoverUploadHelper.HandleUploadAsync(htmlAsJpg, (_, _, _) =>
        {
            called = true;
            return Task.FromResult("unused");
        });
        var second = await CoverUploadHelper.HandleUploadAsync(pngAsJpg, (_, _, _) =>
        {
            called = true;
            return Task.FromResult("unused");
        });

        Assert.False(called);
        Assert.Equal(StatusCodes.Status400BadRequest, Assert.IsAssignableFrom<IStatusCodeHttpResult>(first).StatusCode);
        Assert.Equal(StatusCodes.Status400BadRequest, Assert.IsAssignableFrom<IStatusCodeHttpResult>(second).StatusCode);
    }

    [Fact]
    public async Task HandleUploadAsync_RejectsEmptyOversizedAndUnsupportedExtension()
    {
        var empty = CreateFormFile("empty.jpg", []);
        var oversized = new OversizedFormFile("huge.jpg", CoverUploadHelper.MaxCoverBytes + 1);
        var svg = CreateFormFile("vector.svg", "<svg></svg>"u8.ToArray());

        var emptyResult = await CoverUploadHelper.HandleUploadAsync(empty, (_, _, _) => Task.FromResult("unused"));
        var oversizedResult = await CoverUploadHelper.HandleUploadAsync(oversized, (_, _, _) => Task.FromResult("unused"));
        var svgResult = await CoverUploadHelper.HandleUploadAsync(svg, (_, _, _) => Task.FromResult("unused"));

        Assert.Equal(StatusCodes.Status400BadRequest, Assert.IsAssignableFrom<IStatusCodeHttpResult>(emptyResult).StatusCode);
        Assert.Equal(StatusCodes.Status400BadRequest, Assert.IsAssignableFrom<IStatusCodeHttpResult>(oversizedResult).StatusCode);
        Assert.Equal(StatusCodes.Status400BadRequest, Assert.IsAssignableFrom<IStatusCodeHttpResult>(svgResult).StatusCode);
    }

    [Fact]
    public async Task HandleUploadAsync_TranslatesDomainNotFoundTo404()
    {
        var file = CreateFormFile("cover.jpg", [0xFF, 0xD8, 0xFF, 0xE0]);

        var result = await CoverUploadHelper.HandleUploadAsync(
            file,
            (_, _, _) => throw new DomainNotFoundException("Track not found"));

        Assert.Equal(StatusCodes.Status404NotFound, Assert.IsAssignableFrom<IStatusCodeHttpResult>(result).StatusCode);
    }

    private static IFormFile CreateFormFile(string fileName, byte[] content, string contentType = "application/octet-stream")
    {
        var stream = new MemoryStream(content);
        return new FormFile(stream, 0, content.Length, "file", fileName)
        {
            Headers = new HeaderDictionary(),
            ContentType = contentType
        };
    }

    private sealed class OversizedFormFile(string fileName, long length) : IFormFile
    {
        public string ContentType => "image/jpeg";
        public string ContentDisposition => string.Empty;
        public IHeaderDictionary Headers { get; } = new HeaderDictionary();
        public long Length => length;
        public string Name => "file";
        public string FileName => fileName;
        public void CopyTo(Stream target) => throw new NotSupportedException();
        public Task CopyToAsync(Stream target, CancellationToken cancellationToken = default) => throw new NotSupportedException();
        public Stream OpenReadStream() => throw new NotSupportedException();
    }
}
