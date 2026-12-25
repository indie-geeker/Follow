using System.Text;
using System.Text.RegularExpressions;
using Follow.Shared.DTOs;

namespace Follow.Infrastructure.Services;

/// <param name="Path">Path in the direct-read library, or the uploaded file's name for managed audio.</param>
public sealed record CatalogTrack(Guid Id, string Title, string? Artist, string? Album, string? Path);

/// <summary>
/// Finds the tracks a song list names. Reads plain lines ("artist - title" either way round, a bare
/// title, a file path, or a track ID), CSV/TSV with or without a header, and M3U playlists.
/// </summary>
public static partial class TrackListMatcher
{
    public const int MaxLines = 5000;
    public const int MaxCandidates = 10;

    private sealed record Entry(int Line, string Text, string? Title = null, string? Artist = null,
        string? Album = null, string? Path = null, string? Caption = null);

    public static IReadOnlyList<TrackListLineDto> Match(
        string text, string? fileName, IReadOnlyCollection<CatalogTrack> catalog)
    {
        var byId = catalog.ToDictionary(track => track.Id);
        var byTitle = catalog.ToLookup(track => Normalize(track.Title));
        var byFileName = catalog.Where(track => !string.IsNullOrWhiteSpace(track.Path))
            .ToLookup(track => PathSegments(track.Path!)[^1]);
        return Read(text, fileName).Select(entry =>
        {
            var (found, certain) = Find(entry, byId, byTitle, byFileName);
            // The same song on several albums is one answer: whichever copy is played is then ready.
            var state = found.Count == 0 ? "unmatched"
                : certain && found.Select(track => (Normalize(track.Title), Normalize(track.Artist))).Distinct().Count() == 1
                    ? "matched" : "ambiguous";
            return new TrackListLineDto(entry.Line, entry.Text, state, found.Take(MaxCandidates)
                .Select(track => new TrackListCandidateDto(track.Id, track.Title, track.Artist, track.Album))
                .ToArray());
        }).ToArray();
    }

    private static (List<CatalogTrack> Found, bool Certain) Find(Entry entry, Dictionary<Guid, CatalogTrack> byId,
        ILookup<string, CatalogTrack> byTitle, ILookup<string, CatalogTrack> byFileName)
    {
        if (Guid.TryParse(entry.Text, out var id) || Guid.TryParse(entry.Path, out id))
            return (byId.TryGetValue(id, out var track) ? [track] : [], true);

        List<CatalogTrack> sameName = [];
        if (entry.Path != null)
        {
            (sameName, var certain) = FindByPath(entry.Path, byFileName);
            if (certain) return (sameName, true);
        }

        List<CatalogTrack> found = [];
        if (entry.Title != null)
        {
            found = FindByTags(entry.Title, entry.Artist, entry.Album, byTitle);
            if (found.Count == 0 && entry.Artist != null)
                found = FindByTags(entry.Artist, entry.Title, entry.Album, byTitle);
        }
        else if (entry.Path == null)
        {
            found = FindByText(entry.Text, byTitle);
        }
        if (found.Count == 0 && entry.Caption != null)
            found = FindByText(entry.Caption, byTitle);
        if (found.Count == 0 && entry.Path != null)
            found = FindByText(StripExtension(PathSegments(entry.Path)[^1]), byTitle);
        // A "01.flac" in some other folder is worth offering, but not worth trusting.
        return found.Count > 0 ? (found, true) : (sameName, false);
    }

    private static List<CatalogTrack> FindByText(string text, ILookup<string, CatalogTrack> byTitle)
    {
        var name = text.Normalize(NormalizationForm.FormKC);
        // Titles may contain a separator or start with a number, so the whole text is tried first.
        foreach (var candidate in new[] { name, LeadingNumber().Replace(name, "") }.Distinct())
        {
            var whole = FindByTags(candidate, null, null, byTitle);
            if (whole.Count > 0) return whole;
            foreach (Match separator in Separator().Matches(candidate))
            {
                var left = candidate[..separator.Index];
                var right = candidate[(separator.Index + separator.Length)..];
                if (string.IsNullOrWhiteSpace(left) || string.IsNullOrWhiteSpace(right)) continue;
                var found = FindByTags(right, left, null, byTitle);
                if (found.Count == 0) found = FindByTags(left, right, null, byTitle);
                if (found.Count > 0) return found;
            }
        }
        return [];
    }

    private static List<CatalogTrack> FindByTags(
        string title, string? artist, string? album, ILookup<string, CatalogTrack> byTitle)
    {
        var key = Normalize(title);
        if (key.Length == 0) return [];
        var found = byTitle[key].ToList();
        var artistKey = Normalize(artist);
        if (artistKey.Length > 0)
        {
            var exact = found.Where(track => Normalize(track.Artist) == artistKey).ToList();
            // "A" also stands for "A / B" and the other way round.
            found = exact.Count > 0 ? exact : found.Where(track => Normalize(track.Artist) is { Length: > 0 } other &&
                (ContainsName(other, artistKey) || ContainsName(artistKey, other))).ToList();
        }
        var albumKey = Normalize(album);
        if (albumKey.Length > 0 && found.Where(track => Normalize(track.Album) == albumKey).ToList() is { Count: > 0 } onAlbum)
            found = onAlbum;
        return found;
    }

    private static bool ContainsName(string names, string name) =>
        ArtistSeparator().Split(names).Any(part => part.Trim() == name);

    private static (List<CatalogTrack> Found, bool Certain) FindByPath(
        string path, ILookup<string, CatalogTrack> byFileName)
    {
        // Playlists are written relative to some other folder, so the longest common ending decides.
        var wanted = PathSegments(path);
        var found = byFileName[wanted[^1]].Select(track =>
        {
            var segments = PathSegments(track.Path!);
            var common = CommonEnding(wanted, segments);
            return (Track: track, Common: common, Certain: common > 1 || common == Math.Min(wanted.Length, segments.Length));
        }).ToList();
        if (found.Count == 0) return ([], false);
        var longest = found.Max(item => item.Common);
        var best = found.Where(item => item.Common == longest).ToList();
        return (best.Select(item => item.Track).ToList(), best.All(item => item.Certain));
    }

    private static int CommonEnding(string[] left, string[] right)
    {
        var count = 0;
        while (count < left.Length && count < right.Length && left[^(count + 1)] == right[^(count + 1)]) count++;
        return count;
    }

    private static IEnumerable<Entry> Read(string text, string? fileName)
    {
        var extension = Path.GetExtension(fileName ?? "").ToLowerInvariant();
        var lines = text.TrimStart('\uFEFF').ReplaceLineEndings("\n").Split('\n')
            .Select((value, index) => (Number: index + 1, Text: value.Trim(' ', '\r')))
            .Where(line => !string.IsNullOrWhiteSpace(line.Text)).ToList();
        if (lines.Count == 0) return [];
        if (extension is ".m3u" or ".m3u8" || lines[0].Text.StartsWith("#EXTM3U", StringComparison.OrdinalIgnoreCase))
            return ReadPlaylist(lines);
        var delimiter = extension is ".csv" or ".tsv"
            ? new[] { '\t', ';', ',' }.MaxBy(candidate => lines[0].Text.Count(character => character == candidate))
            : lines.Any(line => line.Text.Trim().Contains('\t')) ? '\t' : (char?)null;
        return delimiter == null
            ? lines.Select(line => LooksLikePath(line.Text)
                ? new Entry(line.Number, line.Text.Trim(), Path: line.Text.Trim())
                : new Entry(line.Number, line.Text.Trim()))
            : ReadTable(lines, delimiter.Value);
    }

    private static IEnumerable<Entry> ReadPlaylist(List<(int Number, string Text)> lines)
    {
        string? caption = null;
        foreach (var (number, text) in lines)
        {
            if (text.StartsWith("#EXTINF:", StringComparison.OrdinalIgnoreCase))
                caption = text.IndexOf(',') is >= 0 and var comma ? text[(comma + 1)..].Trim() : null;
            if (text.StartsWith('#')) continue;
            yield return new Entry(number, text, Path: text, Caption: caption);
            caption = null;
        }
    }

    private static IEnumerable<Entry> ReadTable(List<(int Number, string Text)> lines, char delimiter)
    {
        var rows = lines.Select(line => (line.Number, line.Text, Cells: SplitRow(line.Text, delimiter))).ToList();
        var header = rows[0].Cells.Select(cell => Normalize(cell) switch
        {
            "title" or "name" or "song" or "track" or "标题" or "歌名" or "歌曲" or "曲名" or "歌曲名" or "名称" => "title",
            "artist" or "singer" or "歌手" or "艺术家" or "艺人" or "演唱" or "演唱者" => "artist",
            "album" or "专辑" or "专辑名" => "album",
            "id" or "trackid" or "track id" or "path" or "file" or "路径" or "文件" or "文件路径" or "曲目id" => "path",
            _ => null
        }).ToArray();
        var hasHeader = header.Any(column => column is "title" or "path");
        if (!hasHeader) header = ["title", "artist", "album"];
        string? Cell(string[] cells, string column) =>
            Array.IndexOf(header, column) is >= 0 and var index && index < cells.Length &&
            !string.IsNullOrWhiteSpace(cells[index]) ? cells[index].Trim() : null;
        foreach (var (number, _, cells) in rows.Skip(hasHeader ? 1 : 0))
        {
            var shown = string.Join(" · ", cells.Where(cell => !string.IsNullOrWhiteSpace(cell)).Select(cell => cell.Trim()));
            if (shown.Length == 0) continue;
            // A single filled column is an ordinary line, for example a file saved as CSV by mistake.
            yield return !hasHeader && Cell(cells, "artist") == null && Cell(cells, "title") is { } only
                ? new Entry(number, only, Path: LooksLikePath(only) ? only : null)
                : new Entry(number, shown, Cell(cells, "title"), Cell(cells, "artist"), Cell(cells, "album"),
                    Cell(cells, "path"));
        }
    }

    private static string[] SplitRow(string row, char delimiter)
    {
        var cells = new List<string>();
        var cell = new StringBuilder();
        var quoted = false;
        for (var index = 0; index < row.Length; index++)
        {
            var character = row[index];
            if (character == '"' && quoted && index + 1 < row.Length && row[index + 1] == '"')
            {
                cell.Append('"');
                index++;
            }
            else if (character == '"' && (quoted || cell.Length == 0)) quoted = !quoted;
            else if (character == delimiter && !quoted)
            {
                cells.Add(cell.ToString());
                cell.Clear();
            }
            else cell.Append(character);
        }
        cells.Add(cell.ToString());
        return [.. cells];
    }

    private static bool LooksLikePath(string text) =>
        Follow.Core.Services.AudioFilePolicy.TryGetCanonicalContentType(PathSegments(text)[^1], out _);

    private static string StripExtension(string name) =>
        LooksLikePath(name) ? Path.GetFileNameWithoutExtension(name) : name;

    /// <summary>At least one segment; drops a leading "./", drive, or "file://" along the way.</summary>
    private static string[] PathSegments(string path)
    {
        var plain = path.StartsWith("file://", StringComparison.OrdinalIgnoreCase)
            ? Uri.UnescapeDataString(path["file://".Length..]) : path;
        var segments = Normalize(plain.Replace('\\', '/'))
            .Split('/', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Where(segment => segment != ".").ToArray();
        return segments.Length == 0 ? [""] : segments;
    }

    /// <summary>Ignores case, full-width forms, and the spacing and composition differences of file systems.</summary>
    private static string Normalize(string? text) =>
        text == null ? "" : Whitespace().Replace(text.Normalize(NormalizationForm.FormKC), " ").Trim().ToLowerInvariant();

    [GeneratedRegex(@"\s+")]
    private static partial Regex Whitespace();

    [GeneratedRegex(@"\s+[-–—]\s+|\s*[–—]+\s*|-")]
    private static partial Regex Separator();

    [GeneratedRegex(@"^\s*\d{1,3}\s*[.、)\-_\s]\s*")]
    private static partial Regex LeadingNumber();

    [GeneratedRegex(@"[/&,;、]|\s(?:feat\.?|ft\.?|with|x)\s")]
    private static partial Regex ArtistSeparator();
}
