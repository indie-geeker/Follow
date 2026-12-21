using Follow.Core.Exceptions;

namespace Follow.Core.Services;

public static class AudioFilePolicy
{
    private static readonly IReadOnlyDictionary<string, string> ContentTypes =
        new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            [".mp3"] = "audio/mpeg",
            [".flac"] = "audio/flac",
            [".wav"] = "audio/wav",
            [".aac"] = "audio/aac",
            [".ogg"] = "audio/ogg",
            [".opus"] = "audio/ogg",
            [".m4a"] = "audio/mp4",
            [".aiff"] = "audio/aiff",
            [".aif"] = "audio/aiff"
        };

    private static readonly HashSet<string> IgnoredPathSegments =
        new(StringComparer.OrdinalIgnoreCase)
        {
            "__MACOSX",
            ".Spotlight-V100",
            ".Trashes",
            ".fseventsd",
            ".TemporaryItems",
            ".DocumentRevisions-V100",
            "@eaDir",
            "#recycle",
            "$RECYCLE.BIN",
            "System Volume Information",
            ".git"
        };

    public static bool IsIgnoredSegment(string segment) =>
        string.IsNullOrEmpty(segment) ||
        segment.StartsWith("._", StringComparison.Ordinal) ||
        segment.StartsWith('.') ||
        IgnoredPathSegments.Contains(segment);

    public static bool TryGetCanonicalContentType(
        string fileName,
        out string contentType)
    {
        ArgumentNullException.ThrowIfNull(fileName);
        return ContentTypes.TryGetValue(Path.GetExtension(fileName), out contentType!);
    }

    public static void ValidateCandidate(
        string relativePath,
        long sizeBytes,
        long maximumFileBytes = long.MaxValue,
        int maximumRelativePathLength = MusicImportPathPolicy.DefaultMaximumRelativePathLength)
    {
        var normalizedPath = MusicImportPathPolicy.NormalizeRelativePath(
            relativePath,
            maximumRelativePathLength);
        if (normalizedPath.Split('/', StringSplitOptions.RemoveEmptyEntries).Any(IsIgnoredSegment))
            throw new DomainValidationException("Hidden or system files are not supported.", nameof(relativePath));
        if (!TryGetCanonicalContentType(normalizedPath, out _))
            throw new DomainValidationException("Unsupported audio format.", nameof(relativePath));
        if (sizeBytes <= 0)
            throw new ArgumentOutOfRangeException(nameof(sizeBytes), "Audio file cannot be empty.");
        if (sizeBytes > maximumFileBytes)
        {
            throw new ArgumentOutOfRangeException(
                nameof(sizeBytes),
                $"Audio file exceeds {maximumFileBytes} bytes.");
        }
    }
}
