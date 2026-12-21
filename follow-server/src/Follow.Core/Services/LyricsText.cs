using System.Text;
using System.Text.RegularExpressions;

namespace Follow.Core.Services;

public sealed partial record LyricsText(string Content, bool IsSynced)
{
    public const int MaximumBytes = 1024 * 1024;

    public static LyricsText? Normalize(string? value, bool allowPlain = true)
    {
        if (string.IsNullOrWhiteSpace(value) || value.Length > MaximumBytes ||
            Encoding.UTF8.GetByteCount(value) > MaximumBytes ||
            value.Any(c => char.IsControl(c) && c is not ('\r' or '\n' or '\t')))
            return null;

        var content = value.Replace("\r\n", "\n", StringComparison.Ordinal)
            .Replace('\r', '\n').Trim('\uFEFF', ' ', '\t', '\n');
        var synced = TimedLine().IsMatch(content);
        return content.Length > 0 && (synced || allowPlain)
            ? new LyricsText(content, synced)
            : null;
    }

    [GeneratedRegex(@"(?m)^[\t ]*\[\d{1,3}:[0-5]\d(?:[.:]\d{1,3})?\].*\S", RegexOptions.CultureInvariant)]
    private static partial Regex TimedLine();
}
