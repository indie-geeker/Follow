using Follow.Infrastructure.Options;

namespace Follow.Api.Tests;

public sealed class StorageOptionsTests
{
    [Fact]
    public void DefaultsToMinioProvider()
    {
        var settings = new StorageOptions().ToRuntimeSettings();
        Assert.Equal(StorageProviderKind.Minio, settings.Provider);
        Assert.Equal(string.Empty, settings.LocalRoot);
    }

    [Theory]
    [InlineData("minio", StorageProviderKind.Minio)]
    [InlineData("MinIO", StorageProviderKind.Minio)]
    [InlineData("  ", StorageProviderKind.Minio)]
    public void AcceptsCaseInsensitiveMinioProvider(string provider, StorageProviderKind expected)
    {
        var settings = new StorageOptions { Provider = provider }.ToRuntimeSettings();
        Assert.Equal(expected, settings.Provider);
    }

    [Fact]
    public void RejectsUnknownProvider()
    {
        var options = new StorageOptions { Provider = "s3-magic" };
        Assert.Throws<InvalidOperationException>(() => options.ToRuntimeSettings());
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("relative/path")]
    public void LocalProviderRequiresAbsoluteLocalRoot(string localRoot)
    {
        var options = new StorageOptions
        {
            Provider = "Local",
            LocalRoot = localRoot
        };

        Assert.Throws<InvalidOperationException>(() => options.ToRuntimeSettings());
    }

    [Fact]
    public void LocalProviderRejectsFilesystemRoot()
    {
        var root = Path.GetPathRoot(Path.GetTempPath())!;
        var options = new StorageOptions
        {
            Provider = "Local",
            LocalRoot = root
        };

        Assert.Throws<InvalidOperationException>(() => options.ToRuntimeSettings());
    }

    [Fact]
    public void LocalProviderNormalizesAbsolutePath()
    {
        var tempRoot = Path.Combine(Path.GetTempPath(), "follow-storage-options-test") + Path.DirectorySeparatorChar;
        var settings = new StorageOptions
        {
            Provider = "local",
            LocalRoot = tempRoot
        }.ToRuntimeSettings();

        Assert.Equal(StorageProviderKind.Local, settings.Provider);
        Assert.Equal(Path.TrimEndingDirectorySeparator(Path.GetFullPath(tempRoot)), settings.LocalRoot);
    }
}
