using System.Text.Json;
using Follow.Core.Services;
using Follow.Shared.DTOs;

namespace Follow.Infrastructure.Services;

/// <summary>Counts files a scan skipped, by reason, so left-out music is not hidden among covers.</summary>
internal sealed class IgnoredFileTally
{
    internal sealed record Reason(string Label, bool NeedsAttention);

    public static readonly Reason SymbolicLink = new("符号链接（不会跟随）", true);
    public static readonly Reason Hidden = new("隐藏或系统文件", false);
    private static readonly Reason UnsupportedAudio = new("暂不支持的音频格式，可转换为 FLAC 或 M4A", true);
    private static readonly Reason CueSheet = new("CUE 分轨文件，整轨音频不会自动拆分", true);
    private static readonly Reason EmptyAudio = new("空的音频文件", true);
    private static readonly Reason OversizedAudio = new("音频文件超过大小上限", true);
    private static readonly Reason InvalidPath = new("路径过长或包含不支持的字符", true);
    private static readonly Reason Image = new("封面或图片", false);
    private static readonly Reason Lyrics = new("歌词文件", false);
    private static readonly Reason Other = new("其他非音频文件", false);

    private static readonly HashSet<string> UnsupportedAudioExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".ape", ".wma", ".dsf", ".dff", ".wv", ".tta", ".tak", ".mpc", ".mka", ".ac3", ".dts", ".amr",
        ".ra", ".alac", ".caf", ".m4b", ".m4p", ".ncm", ".mp2", ".oga", ".spx", ".shn"
    };
    private static readonly HashSet<string> ImageExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp", ".tif", ".tiff", ".heic"
    };

    private const int AttentionSamples = 20;
    private const int RoutineSamples = 3;
    private readonly Dictionary<Reason, (int Count, List<string> Samples)> _groups = [];

    public int Total => _groups.Values.Sum(group => group.Count);

    public void Add(Reason reason, string relativePath)
    {
        var (count, samples) = _groups.GetValueOrDefault(reason, (0, []));
        if (samples.Count < (reason.NeedsAttention ? AttentionSamples : RoutineSamples))
            samples.Add(relativePath);
        _groups[reason] = (count + 1, samples);
    }

    public static Reason Classify(string fileName, long length, long maximumFileBytes)
    {
        if (AudioFilePolicy.TryGetCanonicalContentType(fileName, out _))
        {
            return length <= 0 ? EmptyAudio : length > maximumFileBytes ? OversizedAudio : InvalidPath;
        }
        var extension = Path.GetExtension(fileName);
        if (UnsupportedAudioExtensions.Contains(extension)) return UnsupportedAudio;
        if (ImageExtensions.Contains(extension)) return Image;
        if (extension.Equals(".cue", StringComparison.OrdinalIgnoreCase)) return CueSheet;
        return extension.Equals(".lrc", StringComparison.OrdinalIgnoreCase) ? Lyrics : Other;
    }

    public string? Serialize() => _groups.Count == 0
        ? null
        : JsonSerializer.Serialize(_groups
            .OrderByDescending(pair => pair.Key.NeedsAttention)
            .ThenByDescending(pair => pair.Value.Count)
            .Select(pair => new LibrarySyncIgnoredGroupDto(
                pair.Key.Label, pair.Value.Count, pair.Key.NeedsAttention, pair.Value.Samples)));
}
