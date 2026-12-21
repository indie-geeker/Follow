using System.Text;
using Follow.Core.Services;

namespace Follow.Infrastructure.Services;

public static class SidecarLyrics
{
    static SidecarLyrics() => Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);

    public static async Task<LyricsText?> ReadAsync(Stream stream, CancellationToken cancellationToken = default)
    {
        var bytes = new byte[LyricsText.MaximumBytes + 1];
        var length = await stream.ReadAtLeastAsync(bytes, bytes.Length, false, cancellationToken);
        return length > LyricsText.MaximumBytes ? null : Decode(bytes.AsSpan(0, length));
    }

    internal static LyricsText? Decode(ReadOnlySpan<byte> bytes)
    {
        try
        {
            if (bytes.StartsWith(new byte[] { 0xff, 0xfe }))
                return LyricsText.Normalize(new UnicodeEncoding(false, false, true).GetString(bytes[2..]));
            if (bytes.StartsWith(new byte[] { 0xfe, 0xff }))
                return LyricsText.Normalize(new UnicodeEncoding(true, false, true).GetString(bytes[2..]));
            if (bytes.StartsWith(new byte[] { 0xef, 0xbb, 0xbf }))
                return LyricsText.Normalize(new UTF8Encoding(false, true).GetString(bytes[3..]));
            try
            {
                return LyricsText.Normalize(new UTF8Encoding(false, true).GetString(bytes));
            }
            catch (DecoderFallbackException)
            {
                return LyricsText.Normalize(Encoding.GetEncoding(
                    "GB18030", EncoderFallback.ExceptionFallback, DecoderFallback.ExceptionFallback).GetString(bytes));
            }
        }
        catch (DecoderFallbackException)
        {
            return null;
        }
    }

    public static async Task<LyricsText?> ReadForAudioAsync(
        string root, string? relativeAudioPath, int maximumPathLength, CancellationToken cancellationToken)
    {
        if (string.IsNullOrEmpty(root) || string.IsNullOrEmpty(relativeAudioPath)) return null;
        try
        {
            var audio = MusicImportPathPolicy.Resolve(root, relativeAudioPath, maximumPathLength);
            TrackMediaResolver.EnsureNoReparsePoints(root, audio.RelativePath);
            var directoryPath = Path.GetDirectoryName(audio.FullPath)!;
            var stem = Path.GetFileNameWithoutExtension(audio.FullPath);
            var expected = stem + ".lrc";

            // Fast path: check exact .lrc / .LRC filenames directly to avoid scanning large directories.
            FileInfo? resolvedFile = null;
            var lowerCandidate = new FileInfo(Path.Combine(directoryPath, expected));
            if (lowerCandidate.Exists)
            {
                if (MusicImportPathPolicy.IsReparsePoint(lowerCandidate)) return null;
                resolvedFile = lowerCandidate;
            }
            else
            {
                var upperCandidate = new FileInfo(Path.Combine(directoryPath, stem + ".LRC"));
                if (upperCandidate.Exists)
                {
                    if (MusicImportPathPolicy.IsReparsePoint(upperCandidate)) return null;
                    resolvedFile = upperCandidate;
                }
            }

            if (resolvedFile == null)
            {
                var normalizedExpected = expected.Normalize(NormalizationForm.FormC);
                var matches = new DirectoryInfo(directoryPath)
                    .EnumerateFiles()
                    .Where(file =>
                        file.Name.Normalize(NormalizationForm.FormC)
                            .Equals(normalizedExpected, StringComparison.OrdinalIgnoreCase) &&
                        !MusicImportPathPolicy.IsReparsePoint(file))
                    .Take(2).ToArray();
                if (matches.Length != 1) return null;
                resolvedFile = matches[0];
            }

            if (resolvedFile.Length > LyricsText.MaximumBytes) return null;
            await using var stream = resolvedFile.Open(FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            return await ReadAsync(stream, cancellationToken);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException or InvalidOperationException)
        {
            return null;
        }
    }
}
