using System.Text;
using Follow.Core.Interfaces;
using Follow.Core.Services;

namespace Follow.Infrastructure.Services;

public sealed record EmbeddedTrackAssetResult(
    string? CoverUrl,
    string? LyricsUrl,
    IReadOnlyList<string> NewObjectPaths);

public sealed class EmbeddedTrackAssetWriter
{
    private readonly IStorageService _storage;

    public EmbeddedTrackAssetWriter(IStorageService storage)
    {
        _storage = storage;
    }

    public async Task<EmbeddedTrackAssetResult> WriteAsync(
        Guid trackId,
        byte[]? coverData,
        string? coverContentType,
        string? timedLyrics,
        CancellationToken cancellationToken = default,
        LyricsText? sidecar = null)
    {
        if (trackId == Guid.Empty)
            throw new ArgumentException("Track ID is required.", nameof(trackId));

        var cover = ResolveCover(coverData, coverContentType);
        var lyrics = sidecar?.Content ?? EmbeddedLyricsPolicy.Normalize(timedLyrics);
        var newObjectPaths = new List<string>(capacity: 2);
        string? coverUrl = null;
        string? lyricsUrl = null;

        try
        {
            if (cover != null)
            {
                cancellationToken.ThrowIfCancellationRequested();
                await using var coverStream = new MemoryStream(coverData!, writable: false);
                coverUrl = await _storage.UploadFileAsync(
                    coverStream,
                    $"cover{cover.Value.Extension}",
                    cover.Value.ContentType,
                    $"covers/{trackId}");
                newObjectPaths.Add(coverUrl);
            }

            if (lyrics != null)
            {
                cancellationToken.ThrowIfCancellationRequested();
                await using var lyricsStream = new MemoryStream(
                    Encoding.UTF8.GetBytes(lyrics),
                    writable: false);
                lyricsUrl = await _storage.UploadFileAsync(
                    lyricsStream,
                    "lyrics.lrc",
                    "text/plain; charset=utf-8",
                    $"lyrics/{trackId}");
                newObjectPaths.Add(lyricsUrl);
            }

            return new EmbeddedTrackAssetResult(
                coverUrl,
                lyricsUrl,
                newObjectPaths.AsReadOnly());
        }
        catch
        {
            foreach (var objectPath in newObjectPaths.AsEnumerable().Reverse())
            {
                try
                {
                    await _storage.DeleteFileAsync(objectPath);
                }
                catch
                {
                    // Preserve the original write failure.
                }
            }
            throw;
        }
    }

    public const int MaxCoverBytes = 10 * 1024 * 1024;

    public static bool IsSupportedCover(
        byte[]? coverData,
        string? coverContentType) =>
        TryDetectSupportedCover(coverData, coverContentType, out _);

    public static bool TryDetectSupportedCover(
        byte[]? coverData,
        string? coverContentType,
        out string detectedContentType)
    {
        detectedContentType = string.Empty;
        if (coverData is not { Length: > 0 and <= MaxCoverBytes }) return false;
        if (!TryDetectImageFormat(coverData, out detectedContentType)) return false;
        var declared = NormalizeCoverContentType(coverContentType);
        if (declared != null && !string.Equals(declared, detectedContentType, StringComparison.Ordinal))
        {
            detectedContentType = string.Empty;
            return false;
        }
        return true;
    }

    private static (string Extension, string ContentType)? ResolveCover(
        byte[]? coverData,
        string? coverContentType)
    {
        if (coverData is not { Length: > 0 }) return null;
        if (coverData.Length > MaxCoverBytes)
            throw new ArgumentException("Embedded cover exceeds maximum size of 10 MB.", nameof(coverData));
        if (!TryDetectImageFormat(coverData, out var detectedContentType))
            throw new ArgumentException("Embedded cover content is not a valid image.", nameof(coverData));

        var declared = NormalizeCoverContentType(coverContentType);
        if (declared != null && !string.Equals(declared, detectedContentType, StringComparison.Ordinal))
            throw new ArgumentException("Embedded cover content type does not match image header.", nameof(coverContentType));

        return detectedContentType switch
        {
            "image/jpeg" => (".jpg", "image/jpeg"),
            "image/png" => (".png", "image/png"),
            "image/webp" => (".webp", "image/webp"),
            _ => throw new ArgumentException(
                "Embedded cover content type is not supported.",
                nameof(coverContentType))
        };
    }

    private static string? NormalizeCoverContentType(string? contentType) =>
        contentType?.Trim().ToLowerInvariant() switch
        {
            null or "" => null,
            "image/jpeg" or "image/jpg" => "image/jpeg",
            "image/png" => "image/png",
            "image/webp" => "image/webp",
            var other => other
        };

    private static bool TryDetectImageFormat(ReadOnlySpan<byte> header, out string contentType)
    {
        if (header.Length >= 3 && header[0] == 0xFF && header[1] == 0xD8 && header[2] == 0xFF)
        {
            contentType = "image/jpeg";
            return true;
        }
        if (header.Length >= 8 &&
            header[0] == 0x89 && header[1] == 0x50 && header[2] == 0x4E && header[3] == 0x47 &&
            header[4] == 0x0D && header[5] == 0x0A && header[6] == 0x1A && header[7] == 0x0A)
        {
            contentType = "image/png";
            return true;
        }
        if (header.Length >= 12 &&
            header[0] == 0x52 && header[1] == 0x49 && header[2] == 0x46 && header[3] == 0x46 &&
            header[8] == 0x57 && header[9] == 0x45 && header[10] == 0x42 && header[11] == 0x50)
        {
            contentType = "image/webp";
            return true;
        }
        contentType = string.Empty;
        return false;
    }
}
