using Follow.Infrastructure.Services;

namespace Follow.Api.Tests;

public class ImportObjectPathContractTests
{
    [Theory]
    [InlineData("tracks/import/item-id/audio.mp3")]
    [InlineData("tracks/import/0123456789/audio.flac")]
    [InlineData("tracks/staging/0123456789/source.flac")]
    public void ImportObjectPath_AcceptsOnlyManagedRelativeKeys(string objectPath)
    {
        MinioStorageService.ValidateImportObjectPath(objectPath);
    }

    [Fact]
    public void ImportObjectPath_BuildsIsolatedStagingKeyFromItemId()
    {
        var itemId = Guid.Parse("00112233-4455-6677-8899-aabbccddeeff");

        var path = ImportObjectPath.BuildStaging(itemId, ".FLAC");

        Assert.Equal("tracks/staging/00112233445566778899aabbccddeeff/source.flac", path);
        MinioStorageService.ValidateImportObjectPath(path);
    }

    [Theory]
    [InlineData(".mp3")]
    [InlineData(".flac")]
    [InlineData(".wav")]
    [InlineData(".aac")]
    [InlineData(".ogg")]
    [InlineData(".opus")]
    [InlineData(".m4a")]
    [InlineData(".aiff")]
    [InlineData(".aif")]
    [InlineData(".OPUS")]
    [InlineData(".AIFF")]
    public void ImportObjectPath_SupportsAllAudioFilePolicyExtensions(string extension)
    {
        var itemId = Guid.Parse("00112233-4455-6677-8899-aabbccddeeff");
        var groupId = Guid.Parse("11223344-5566-7788-99aa-bbccddeeff00");

        var staging = ImportObjectPath.BuildStaging(itemId, extension);
        var revision = ImportObjectPath.BuildRevision(groupId, 1, itemId, extension);

        Assert.EndsWith(extension.ToLowerInvariant(), staging, StringComparison.Ordinal);
        Assert.EndsWith(extension.ToLowerInvariant(), revision, StringComparison.Ordinal);
        MinioStorageService.ValidateImportObjectPath(staging);
        MinioStorageService.ValidateImportObjectPath(revision);
    }

    [Theory]
    [InlineData("tracks/other/audio.mp3")]
    [InlineData("covers/import/item/audio.mp3")]
    [InlineData("/tracks/import/item/audio.mp3")]
    [InlineData("tracks/import/../audio.mp3")]
    [InlineData("tracks/import/item\\audio.mp3")]
    [InlineData("tracks/import//audio.mp3")]
    [InlineData("https://storage/tracks/import/item/audio.mp3")]
    public void ImportObjectPath_RejectsUnmanagedOrAmbiguousKeys(string objectPath)
    {
        Assert.Throws<ArgumentException>(() =>
            MinioStorageService.ValidateImportObjectPath(objectPath));
    }
}
