using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace Follow.Infrastructure.Services;

internal static class TrackAudioVersion
{
    public static string Create(Follow.Core.Entities.Track track) =>
        Create(track.ContentSha256, track.FilePath, track.FileSizeBytes, track.ExternalFileModifiedAt);

    public static string Create(byte[]? sha256, string storageKey, long? size, DateTime? modifiedAt)
    {
        var hash = sha256 is { Length: 32 } ? Convert.ToHexStringLower(sha256) : null;
        // Direct files keep their version across moves when their bytes are unchanged.
        // Managed replacements publish a new immutable object even for identical bytes.
        if (modifiedAt.HasValue && hash != null) return hash;

        var identity = modifiedAt.HasValue
            ? string.Create(CultureInfo.InvariantCulture, $"{size}\n{modifiedAt.Value.Ticks}")
            : string.Create(CultureInfo.InvariantCulture, $"{storageKey}\n{size}\n{hash}");
        return Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(identity)));
    }
}
