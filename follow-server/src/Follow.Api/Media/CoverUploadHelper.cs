using Follow.Core.Exceptions;

namespace Follow.Api.Media;

public static class CoverUploadHelper
{
    public const long MaxCoverBytes = 10L * 1024 * 1024;
    public const long MaxLyricsBytes = 1L * 1024 * 1024;

    private static readonly Dictionary<string, string> ExtensionToContentType = new(StringComparer.OrdinalIgnoreCase)
    {
        [".jpg"] = "image/jpeg",
        [".jpeg"] = "image/jpeg",
        [".png"] = "image/png",
        [".webp"] = "image/webp",
        [".gif"] = "image/gif"
    };

    public static bool TryDetectImageFormat(ReadOnlySpan<byte> header, out string contentType)
    {
        // JPEG: FF D8 FF
        if (header.Length >= 3 &&
            header[0] == 0xFF &&
            header[1] == 0xD8 &&
            header[2] == 0xFF)
        {
            contentType = "image/jpeg";
            return true;
        }

        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if (header.Length >= 8 &&
            header[0] == 0x89 &&
            header[1] == 0x50 &&
            header[2] == 0x4E &&
            header[3] == 0x47 &&
            header[4] == 0x0D &&
            header[5] == 0x0A &&
            header[6] == 0x1A &&
            header[7] == 0x0A)
        {
            contentType = "image/png";
            return true;
        }

        // GIF87a / GIF89a
        if (header.Length >= 6 &&
            header[0] == 0x47 &&
            header[1] == 0x49 &&
            header[2] == 0x46 &&
            header[3] == 0x38 &&
            (header[4] == 0x37 || header[4] == 0x39) &&
            header[5] == 0x61)
        {
            contentType = "image/gif";
            return true;
        }

        // WebP: RIFF....WEBP
        if (header.Length >= 12 &&
            header[0] == 0x52 &&
            header[1] == 0x49 &&
            header[2] == 0x46 &&
            header[3] == 0x46 &&
            header[8] == 0x57 &&
            header[9] == 0x45 &&
            header[10] == 0x42 &&
            header[11] == 0x50)
        {
            contentType = "image/webp";
            return true;
        }

        contentType = string.Empty;
        return false;
    }

    public static async Task<IResult> HandleUploadAsync(
        IFormFile file,
        Func<Stream, string, string, Task<string>> uploadAsync,
        CancellationToken cancellationToken = default)
    {
        if (file.Length == 0)
            return Results.BadRequest(new { error = "No file uploaded" });

        if (file.Length > MaxCoverBytes)
            return Results.BadRequest(new { error = "Cover image exceeds maximum size of 10 MB." });

        var extension = Path.GetExtension(file.FileName).ToLowerInvariant();
        if (!ExtensionToContentType.TryGetValue(extension, out var expectedContentType))
            return Results.BadRequest(new { error = "Unsupported image format. Use JPG, PNG, WebP or GIF." });

        await using var rawStream = file.OpenReadStream();
        var headerBuffer = new byte[12];
        var headerBytesRead = await ReadHeaderAsync(rawStream, headerBuffer, cancellationToken);
        if (!TryDetectImageFormat(headerBuffer.AsSpan(0, headerBytesRead), out var detectedContentType) ||
            !string.Equals(detectedContentType, expectedContentType, StringComparison.Ordinal))
        {
            return Results.BadRequest(new { error = "Invalid image file content. Supported formats: JPG, PNG, WebP, GIF." });
        }

        Stream uploadStream;
        MemoryStream? bufferedStream = null;
        if (rawStream.CanSeek)
        {
            rawStream.Position = 0;
            uploadStream = rawStream;
        }
        else
        {
            bufferedStream = new MemoryStream(checked((int)file.Length));
            await bufferedStream.WriteAsync(headerBuffer.AsMemory(0, headerBytesRead), cancellationToken);
            await rawStream.CopyToAsync(bufferedStream, cancellationToken);
            bufferedStream.Position = 0;
            uploadStream = bufferedStream;
        }

        try
        {
            var coverUrl = await uploadAsync(uploadStream, file.FileName, detectedContentType);
            return Results.Ok(new { coverUrl });
        }
        catch (DomainNotFoundException ex)
        {
            return Results.NotFound(new { error = ex.Message });
        }
        finally
        {
            if (bufferedStream != null)
                await bufferedStream.DisposeAsync();
        }
    }

    private static async Task<int> ReadHeaderAsync(
        Stream stream,
        byte[] buffer,
        CancellationToken cancellationToken)
    {
        var totalRead = 0;
        while (totalRead < buffer.Length)
        {
            var read = await stream.ReadAsync(
                buffer.AsMemory(totalRead, buffer.Length - totalRead),
                cancellationToken);
            if (read == 0) break;
            totalRead += read;
        }
        return totalRead;
    }
}
