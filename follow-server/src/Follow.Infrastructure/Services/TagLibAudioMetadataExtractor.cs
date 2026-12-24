using Follow.Core.Interfaces;
using Follow.Core.Services;

namespace Follow.Infrastructure.Services;

public sealed class TagLibAudioMetadataExtractor : IAudioMetadataExtractor
{
    public Task<AudioMetadata> ExtractAsync(
        Stream source,
        string fileName,
        CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(source);
        if (!source.CanRead || !source.CanSeek)
            throw new ArgumentException("Metadata source must be readable and seekable.", nameof(source));
        cancellationToken.ThrowIfCancellationRequested();
        source.Position = 0;
        using var tagFile = TagLib.File.Create(new StreamFileAbstraction(source, fileName));
        cancellationToken.ThrowIfCancellationRequested();

        var container = Path.GetExtension(fileName).TrimStart('.').ToLowerInvariant();
        var audioCodecs = tagFile.Properties.Codecs
            .Where(codec => codec != null &&
                (codec.MediaTypes & TagLib.MediaTypes.Audio) != 0)
            .ToArray();
        var codec = NormalizeCodec(
            audioCodecs.FirstOrDefault()?.Description ?? tagFile.Properties.Description,
            container);
        var duration = tagFile.Properties.Duration;
        var picture = tagFile.Tag.Pictures.FirstOrDefault(candidate =>
            candidate.Data.Count is > 0 and <= (int)EmbeddedTrackAssetWriter.MaxCoverBytes &&
            EmbeddedTrackAssetWriter.TryDetectSupportedCover(
                candidate.Data.Data,
                NormalizeCoverContentType(candidate.MimeType),
                out _));
        var coverData = picture?.Data.Data.ToArray();
        string? coverContentType = null;
        if (coverData != null &&
            EmbeddedTrackAssetWriter.TryDetectSupportedCover(
                coverData,
                NormalizeCoverContentType(picture?.MimeType),
                out var detectedCoverType))
        {
            coverContentType = detectedCoverType;
        }
        else
        {
            coverData = null;
        }

        var albumArtist = SanitizeTagText(
            tagFile.Tag.AlbumArtists
                .FirstOrDefault(candidate => !string.IsNullOrWhiteSpace(SanitizeTagText(candidate))));
        var trackNumber = tagFile.Tag.Track is > 0 and <= 9999 ? (int?)tagFile.Tag.Track : null;
        var discNumber = tagFile.Tag.Disc is > 0 and <= 999 ? (int?)tagFile.Tag.Disc : null;
        var year = tagFile.Tag.Year is >= 1000 and <= 3000 ? (int?)tagFile.Tag.Year : null;
        var sanitizedTitle = SanitizeTagText(tagFile.Tag.Title)
            ?? SanitizeTagText(Path.GetFileNameWithoutExtension(fileName))
            ?? "Untitled";
        var sanitizedArtist = SanitizeTagText(
            tagFile.Tag.Performers
                .FirstOrDefault(candidate => !string.IsNullOrWhiteSpace(SanitizeTagText(candidate))));
        var sanitizedAlbum = SanitizeTagText(tagFile.Tag.Album);

        var timedLyrics = EmbeddedLyricsPolicy.Normalize(tagFile.Tag.Lyrics);
        var plainLyrics = timedLyrics == null
            ? LyricsText.Normalize(tagFile.Tag.Lyrics, allowPlain: true)?.Content
            : null;

        var metadata = new AudioMetadata(
            sanitizedTitle,
            sanitizedArtist,
            sanitizedAlbum,
            (int)Math.Ceiling(tagFile.Properties.Duration.TotalSeconds),
            tagFile.Properties.AudioBitrate,
            container,
            coverData,
            coverContentType,
            Codec: codec,
            Container: container,
            IsLossless: InferLossless(audioCodecs, codec),
            SampleRateHz: PositiveOrNull(tagFile.Properties.AudioSampleRate),
            BitDepth: PositiveOrNull(tagFile.Properties.BitsPerSample),
            Channels: PositiveOrNull(tagFile.Properties.AudioChannels),
            BitRateKbps: PositiveOrNull(tagFile.Properties.AudioBitrate),
            ExactDurationMilliseconds: checked((long)Math.Round(duration.TotalMilliseconds)),
            TimedLyrics: timedLyrics,
            AlbumArtist: albumArtist,
            TrackNumber: trackNumber,
            DiscNumber: discNumber,
            Year: year,
            PlainLyrics: plainLyrics);
        return Task.FromResult(metadata);
    }

    private static string? SanitizeTagText(string? value, int maxLength = 512)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var cleaned = value.Contains('\0', StringComparison.Ordinal)
            ? value.Replace("\0", string.Empty, StringComparison.Ordinal).Trim()
            : value.Trim();
        if (cleaned.Length == 0) return null;
        cleaned = cleaned.Normalize(System.Text.NormalizationForm.FormC);
        return cleaned.Length <= maxLength ? cleaned : cleaned[..maxLength];
    }

    private static int? PositiveOrNull(int value) => value > 0 ? value : null;

    private static bool? InferLossless(
        IReadOnlyCollection<TagLib.ICodec> codecs,
        string normalizedCodec)
    {
        if (codecs.Count > 0)
            return codecs.Any(candidate => candidate is TagLib.ILosslessAudioCodec);
        return normalizedCodec switch
        {
            "flac" or "alac" or "pcm" => true,
            "aac" or "mp3" or "opus" or "vorbis" => false,
            _ => null
        };
    }

    private static string NormalizeCodec(string? description, string container)
    {
        var value = description?.Trim().ToLowerInvariant() ?? string.Empty;
        if (value.Contains("flac", StringComparison.Ordinal)) return "flac";
        if (value.Contains("alac", StringComparison.Ordinal)) return "alac";
        if (value.Contains("aac", StringComparison.Ordinal)) return "aac";
        if (value.Contains("mp4a", StringComparison.Ordinal)) return "aac";
        if (value.Contains("mpeg audio layer 3", StringComparison.Ordinal) ||
            value.Contains("mp3", StringComparison.Ordinal)) return "mp3";
        if (value.Contains("opus", StringComparison.Ordinal)) return "opus";
        if (value.Contains("vorbis", StringComparison.Ordinal)) return "vorbis";
        if (value.Contains("aiff", StringComparison.Ordinal) ||
            value.Contains("wave", StringComparison.Ordinal) ||
            value.Contains("pcm", StringComparison.Ordinal)) return "pcm";
        return container;
    }
    private static string? NormalizeCoverContentType(string? contentType) =>
        contentType?.Trim().ToLowerInvariant() switch
        {
            "image/jpeg" or "image/jpg" or "jpg" or "jpeg" => "image/jpeg",
            "image/png" or "png" => "image/png",
            "image/webp" or "webp" => "image/webp",
            _ => null
        };

    private sealed class StreamFileAbstraction : TagLib.File.IFileAbstraction
    {
        private readonly Stream _source;

        public StreamFileAbstraction(Stream source, string fileName)
        {
            _source = source;
            Name = fileName;
        }

        public string Name { get; }
        public Stream ReadStream => _source;
        public Stream WriteStream => _source;

        public void CloseStream(Stream stream)
        {
            // The processor owns the single read handle across hash, metadata, and upload.
        }
    }
}
