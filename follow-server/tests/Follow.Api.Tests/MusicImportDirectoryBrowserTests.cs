using System.Text.Json;
using Follow.Infrastructure.Services;

namespace Follow.Api.Tests;

public class MusicImportDirectoryBrowserTests
{
    [Fact]
    public void Browse_ListsOnlyImmediateDirectoriesAndReturnsRelativePaths()
    {
        using var source = new TemporaryDirectory();
        Directory.CreateDirectory(Path.Combine(source.Path, "无损", "古典"));
        Directory.CreateDirectory(Path.Combine(source.Path, "流行"));
        File.WriteAllText(Path.Combine(source.Path, "song.mp3"), "audio");
        var browser = Browser(source.Path);

        var root = browser.Browse();
        Assert.Null(root.ParentRelativeDirectory);
        Assert.Equal("", root.RelativeDirectory);
        Assert.Equal(2, root.TotalCount);
        Assert.DoesNotContain(root.Directories, directory => directory.Name is "古典" or "song.mp3");
        var nested = browser.Browse("无损");
        Assert.Equal("", nested.ParentRelativeDirectory);
        Assert.Equal("无损/古典", Assert.Single(nested.Directories).RelativePath);
        var leaf = browser.Browse("无损/古典");
        Assert.Equal("无损", leaf.ParentRelativeDirectory);
        Assert.Empty(leaf.Directories);
        Assert.DoesNotContain(source.Path, JsonSerializer.Serialize(root));
        Assert.DoesNotContain(source.Path, JsonSerializer.Serialize(nested));
    }

    [Fact]
    public void Browse_SortsBeforePagingAndClampsPageAfterDirectoriesDisappear()
    {
        using var source = new TemporaryDirectory();
        foreach (var name in new[] { "z", "B", "a" }) Directory.CreateDirectory(Path.Combine(source.Path, name));
        var browser = Browser(source.Path);
        var first = browser.Browse(pageSize: 2);
        var second = browser.Browse(page: 2, pageSize: 2);
        Assert.Equal(new[] { "a", "B" }, first.Directories.Select(directory => directory.Name));
        Assert.Equal("z", Assert.Single(second.Directories).Name);
        Assert.Equal(2, second.TotalPages);
        Directory.Delete(Path.Combine(source.Path, "z"));
        var refreshed = browser.Browse(page: 2, pageSize: 2);
        Assert.Equal(1, refreshed.Page);
        Assert.Equal(2, refreshed.Directories.Count);
    }

    [Theory]
    [InlineData("../outside")]
    [InlineData("/etc")]
    [InlineData("child/../outside")]
    [InlineData("child\\nested")]
    [InlineData("child\u0000")]
    public void Browse_RejectsUnsafePaths(string path)
    {
        using var source = new TemporaryDirectory();
        Assert.ThrowsAny<ArgumentException>(() => Browser(source.Path).Browse(path));
    }

    [Fact]
    public void Browse_HidesLinksAndRejectsDirectAndNestedTraversalThroughLinks()
    {
        using var source = new TemporaryDirectory();
        using var outside = new TemporaryDirectory();
        Directory.CreateDirectory(Path.Combine(outside.Path, "nested"));
        Directory.CreateSymbolicLink(Path.Combine(source.Path, "linked"), outside.Path);
        var browser = Browser(source.Path);
        Assert.Empty(browser.Browse().Directories);
        Assert.ThrowsAny<ArgumentException>(() => browser.Browse("linked"));
        Assert.ThrowsAny<ArgumentException>(() => browser.Browse("linked/nested"));
        Assert.ThrowsAny<ArgumentException>(() => Browser(Path.Combine(source.Path, "linked")).Browse());
    }

    [Fact]
    public void Browse_DisabledMissingAndCancelledRequestsDoNotReturnDirectories()
    {
        var disabled = new MusicImportDirectoryBrowser(new MusicImportRuntimeSettings());
        Assert.ThrowsAny<InvalidOperationException>(() => disabled.Browse());
        using var source = new TemporaryDirectory();
        Assert.Throws<DirectoryNotFoundException>(() => Browser(source.Path).Browse("missing"));
        using var cancellation = new CancellationTokenSource();
        cancellation.Cancel();
        Assert.Throws<OperationCanceledException>(() => Browser(source.Path).Browse(cancellationToken: cancellation.Token));
    }

    [Theory]
    [InlineData(0, 20)]
    [InlineData(1, 0)]
    [InlineData(1, 101)]
    [InlineData(int.MaxValue, 20)]
    public void Browse_RejectsInvalidPagination(int page, int pageSize)
    {
        using var source = new TemporaryDirectory();
        Assert.ThrowsAny<ArgumentException>(() => Browser(source.Path).Browse(page: page, pageSize: pageSize));
    }

    private static MusicImportDirectoryBrowser Browser(string path) =>
        new(MusicImportScannerTests.EnabledSettings(path));
}
