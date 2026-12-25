using Follow.Infrastructure.Services;

namespace Follow.Api.Tests;

public sealed class TrackListMatcherTests
{
    private static readonly CatalogTrack Sunny = Track("晴天", "周杰伦", "叶惠美", "周杰伦/叶惠美/03. 晴天.flac");
    private static readonly CatalogTrack Hello = Track("Hello", "Adele", "25", "Adele/25/01.flac");
    private static readonly CatalogTrack OtherHello = Track("Hello", "Lionel Richie", "Can't Slow Down", "Lionel/01 Hello.mp3");
    private static readonly CatalogTrack Problems = Track("99 Problems", "Jay-Z", null, "Jay-Z/99 Problems.mp3");
    private static readonly CatalogTrack Duet = Track("千里之外", "周杰伦/费玉清", "依然范特西", "周杰伦/依然范特西/02.flac");
    private static readonly CatalogTrack Hyphen = Track("Anti-Hero", "Taylor Swift", "Midnights", "Taylor/Anti-Hero.m4a");
    private static readonly CatalogTrack Live = Track("晴天", "周杰伦", "演唱会", "周杰伦/演唱会/07.flac");

    [Theory]
    [InlineData("周杰伦 - 千里之外")]
    [InlineData("千里之外 - 周杰伦")]
    [InlineData("周杰伦-千里之外")]
    [InlineData("费玉清 — 千里之外")]
    [InlineData("12. 千里之外")]
    [InlineData("  千里之外  ")]
    [InlineData("千里之外\t周杰伦")]
    [InlineData("依然范特西/02.flac")]
    public void PlainLines_FindTheTrack(string line) => Assert.Equal([Duet.Id], Matched(line, null));

    [Theory]
    [InlineData("jay-z - 99 problems")]
    [InlineData("99 Problems")]
    [InlineData("Ｊａｙ－Ｚ － ９９ Problems")]
    public void NumbersHyphensAndWidth_DoNotGetInTheWay(string line) => Assert.Equal([Problems.Id], Matched(line, null));

    [Fact]
    public void TitleWithAHyphen_IsNotTornApart() => Assert.Equal([Hyphen.Id], Matched("Anti-Hero", null));

    [Fact]
    public void SameTitleByDifferentArtists_IsLeftToTheAdministrator()
    {
        var line = Assert.Single(Match("Hello", null));
        Assert.Equal("ambiguous", line.State);
        Assert.Equal(2, line.Candidates.Count);
        Assert.Equal([Hello.Id], Matched("Adele - Hello", null));
    }

    [Fact]
    public void SameSongOnTwoAlbums_CountsAsFoundUnlessTheAlbumIsNamed()
    {
        Assert.Equal([Sunny.Id, Live.Id], Matched("周杰伦 - 晴天", null));
        Assert.Equal([Live.Id], Matched("歌名,歌手,专辑\n晴天,周杰伦,演唱会", "list.csv"));
    }

    [Theory]
    [InlineData("Title,Artist\n\"Hello\",\"Lionel Richie\"")]
    [InlineData("Artist;Title\nLionel Richie;Hello")]
    [InlineData("Hello,Lionel Richie")]
    [InlineData("\uFEFF文件路径\nLionel/01 Hello.mp3")]
    public void Tables_AreReadByHeaderOrInOrder(string text) => Assert.Equal([OtherHello.Id], Matched(text, "songs.csv"));

    [Fact]
    public void Playlist_UsesPathsThenCaptions()
    {
        var lines = Match("""
            #EXTM3U
            #EXTINF:225,Someone - Something
            /Volumes/Music/Adele/25/01.flac
            #EXTINF:270,Lionel Richie - Hello
            D:\elsewhere\track.flac
            file:///music/%E5%91%A8%E6%9D%B0%E4%BC%A6/%E5%8F%B6%E6%83%A0%E7%BE%8E/03.%20%E6%99%B4%E5%A4%A9.flac
            unknown.flac
            """, "party.m3u8");
        Assert.Equal(["matched", "matched", "matched", "unmatched"], lines.Select(line => line.State));
        Assert.Equal([Hello.Id, OtherHello.Id, Sunny.Id], lines.Take(3).Select(line => line.Candidates[0].Id));
        Assert.Equal(3, lines[0].Line);
    }

    [Fact]
    public void SameFileNameInAnotherFolder_IsOnlyOffered()
    {
        var line = Assert.Single(Match("Unknown Album/01.flac", null));
        Assert.Equal(("ambiguous", Hello.Id), (line.State, line.Candidates[0].Id));
    }

    [Fact]
    public void Ids_AreTakenLiterally()
    {
        Assert.Equal([Hello.Id], Matched(Hello.Id.ToString(), null));
        Assert.Equal("unmatched", Assert.Single(Match(Guid.NewGuid().ToString(), null)).State);
    }

    private static IReadOnlyList<Follow.Shared.DTOs.TrackListLineDto> Match(string text, string? fileName) =>
        TrackListMatcher.Match(text, fileName, [Sunny, Hello, OtherHello, Problems, Duet, Hyphen, Live]);

    private static Guid[] Matched(string text, string? fileName)
    {
        var line = Assert.Single(Match(text, fileName));
        Assert.Equal("matched", line.State);
        return line.Candidates.Select(candidate => candidate.Id).ToArray();
    }

    private static CatalogTrack Track(string title, string artist, string? album, string path) =>
        new(Guid.NewGuid(), title, artist, album, path);
}
