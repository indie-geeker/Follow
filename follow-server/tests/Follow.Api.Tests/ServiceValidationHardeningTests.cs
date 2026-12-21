using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Models;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

namespace Follow.Api.Tests;

public sealed class ServiceValidationHardeningTests
{
    [Fact]
    public async Task UserMusicService_AddToPlayHistory_ValidatesDurationAndTrackExistence()
    {
        await using var context = CreateContext();
        var user = new User { Username = "listener", Email = "listener@example.com", PasswordHash = "hash" };
        var track = new Track { Title = "Song", FilePath = "tracks/song.mp3" };
        context.AddRange(user, track);
        await context.SaveChangesAsync();
        var service = new UserMusicService(context);

        await Assert.ThrowsAsync<DomainValidationException>(() =>
            service.AddToPlayHistoryAsync(user.Id, track.Id, -1));
        await Assert.ThrowsAsync<DomainNotFoundException>(() =>
            service.AddToPlayHistoryAsync(user.Id, Guid.NewGuid(), 10));

        await service.AddToPlayHistoryAsync(user.Id, track.Id, 0);
        var history = await service.GetPlayHistoryAsync(user.Id);
        Assert.Single(history);
        Assert.Equal(track.Id, history[0].Track.Id);
        Assert.Equal(0, history[0].PlayDurationSeconds);
    }

    [Fact]
    public async Task MetadataServices_RejectBlankNamesAndTitles()
    {
        await using var context = CreateContext();
        var user = new User { Username = "creator", Email = "creator@example.com", PasswordHash = "hash" };
        context.Users.Add(user);
        await context.SaveChangesAsync();

        var storage = new StubStorageService();
        var queue = new StorageDeletionQueue(context);
        var artistService = new ArtistService(context, storage, queue, NullLogger<ArtistService>.Instance);
        var albumService = new AlbumService(context, storage, queue, NullLogger<AlbumService>.Instance);
        var tagService = new TagService(context);
        var playlistService = new PlaylistService(context);

        await Assert.ThrowsAsync<DomainValidationException>(() => artistService.CreateArtistAsync(new CreateArtistRequest("   ", null)));
        await Assert.ThrowsAsync<DomainValidationException>(() => artistService.UpdateArtistAsync(Guid.NewGuid(), new UpdateArtistRequest("", null)));
        await Assert.ThrowsAsync<DomainValidationException>(() => albumService.CreateAlbumAsync(new CreateAlbumRequest("  ", 2024, null)));
        await Assert.ThrowsAsync<DomainValidationException>(() => albumService.UpdateAlbumAsync(Guid.NewGuid(), new UpdateAlbumRequest("", 2024, null)));
        await Assert.ThrowsAsync<DomainValidationException>(() => tagService.CreateTagAsync(new CreateTagRequest("  ", "风格")));
        await Assert.ThrowsAsync<DomainValidationException>(() => tagService.UpdateTagAsync(Guid.NewGuid(), new UpdateTagRequest("", "风格")));
        await Assert.ThrowsAsync<DomainValidationException>(() => playlistService.CreatePlaylistAsync(user.Id, new CreatePlaylistRequest("   ", null, false)));
        await Assert.ThrowsAsync<DomainValidationException>(() => playlistService.UpdatePlaylistAsync(Guid.NewGuid(), user.Id, new UpdatePlaylistRequest("", null, false)));
    }

    [Fact]
    public async Task UploadCoverAndLyrics_ThrowDomainNotFoundWhenEntityMissing()
    {
        await using var context = CreateContext();
        var storage = new StubStorageService();
        var queue = new StorageDeletionQueue(context);
        var trackService = new TrackService(context, storage, queue, NullLogger<TrackService>.Instance);
        var artistService = new ArtistService(context, storage, queue, NullLogger<ArtistService>.Instance);
        var albumService = new AlbumService(context, storage, queue, NullLogger<AlbumService>.Instance);

        await Assert.ThrowsAsync<DomainNotFoundException>(() =>
            trackService.UploadTrackCoverAsync(Guid.NewGuid(), new MemoryStream([1]), "c.jpg", "image/jpeg"));
        await Assert.ThrowsAsync<DomainNotFoundException>(() =>
            trackService.UploadTrackLyricsAsync(Guid.NewGuid(), new MemoryStream([1]), "l.lrc", "text/plain"));
        await Assert.ThrowsAsync<DomainNotFoundException>(() =>
            artistService.UploadArtistCoverAsync(Guid.NewGuid(), new MemoryStream([1]), "c.jpg", "image/jpeg"));
        await Assert.ThrowsAsync<DomainNotFoundException>(() =>
            albumService.UploadAlbumCoverAsync(Guid.NewGuid(), new MemoryStream([1]), "c.jpg", "image/jpeg"));
    }

    [Fact]
    public async Task AdminService_DeleteUser_DistinguishesNotFoundFromLastAdminConflict()
    {
        await using var context = CreateContext();
        var admin = new User
        {
            Username = "onlyadmin",
            Email = "onlyadmin@example.com",
            PasswordHash = "hash",
            Role = UserRole.Admin
        };
        context.Users.Add(admin);
        await context.SaveChangesAsync();
        var service = new AdminService(context, new StubPasswordHasher());

        Assert.False(await service.DeleteUserAsync(Guid.NewGuid()));
        await Assert.ThrowsAsync<DomainConflictException>(() => service.DeleteUserAsync(admin.Id));

        var secondAdmin = new User
        {
            Username = "secondadmin",
            Email = "secondadmin@example.com",
            PasswordHash = "hash",
            Role = UserRole.Admin
        };
        context.Users.Add(secondAdmin);
        await context.SaveChangesAsync();

        Assert.True(await service.DeleteUserAsync(admin.Id));
    }

    [Fact]
    public async Task FpcalcAudioFingerprintService_CachesVerifiedVersionAcrossExtractions()
    {
        if (OperatingSystem.IsWindows()) return;

        using var dir = new TemporaryDirectory();
        var counterPath = Path.Combine(dir.Path, "version-count.txt");
        var scriptPath = Path.Combine(dir.Path, "fpcalc-cached");
        await File.WriteAllTextAsync(scriptPath, $$"""
            #!/bin/sh
            set -eu
            if [ "$1" = "-version" ]; then
              echo "x" >> "{{counterPath}}"
              echo "fpcalc version 1.6.1"
              exit 0
            fi
            printf '{"duration":18.0,"fingerprint":[1,2,3]}'
            """);
        File.SetUnixFileMode(
            scriptPath,
            UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);

        var service = new FpcalcAudioFingerprintService(
            Options.Create(new AudioFingerprintOptions
            {
                ExecutablePath = scriptPath,
                Algorithm = 2,
                MaximumLengthSeconds = 120,
                Timeout = TimeSpan.FromSeconds(5),
                RequiredVersionPrefix = "1.6."
            }),
            NullLogger<FpcalcAudioFingerprintService>.Instance);

        await service.ExtractAsync(new MemoryStream([1, 2, 3]), TimeSpan.FromSeconds(18));
        await service.ExtractAsync(new MemoryStream([4, 5, 6]), TimeSpan.FromSeconds(18));

        var versionCalls = (await File.ReadAllLinesAsync(counterPath)).Length;
        Assert.Equal(1, versionCalls);
    }

    [Fact]
    public async Task GroupingService_PreFiltersExistingTracksByDurationWindow()
    {
        await using var context = CreateContext();
        var batch = new MusicImportBatch
        {
            RequestedByUserId = Guid.NewGuid(),
            ClientRequestId = Guid.NewGuid().ToString("N"),
            Status = MusicImportBatchStatus.Grouping
        };
        var frames = Enumerable.Repeat(0x12345678u, 80).ToArray();
        var encoded = AudioFingerprintPayloadCodec.Encode(frames);
        var farTrack = new Track
        {
            Title = "far-duration",
            FilePath = "tracks/far.flac",
            ExactDurationMilliseconds = 300_000,
            FingerprintVersion = "1.6.1",
            FingerprintAlgorithm = 2,
            FingerprintPayload = encoded,
            FingerprintFrameCount = frames.Length,
            FingerprintDurationMilliseconds = 10_000
        };
        var item = new MusicImportItem
        {
            Batch = batch,
            BatchId = batch.Id,
            RelativePath = "song.flac",
            OriginalFileName = "song.flac",
            Extension = ".flac",
            SizeBytes = 100,
            SourceModifiedAt = DateTime.UtcNow,
            Status = MusicImportItemStatus.Pending,
            Stage = MusicImportItemStage.Analyzed,
            ContentSha256 = Enumerable.Repeat((byte)5, 32).ToArray(),
            ExactDurationMilliseconds = 10_000,
            FingerprintVersion = "1.6.1",
            FingerprintAlgorithm = 2,
            FingerprintPayload = encoded,
            FingerprintFrameCount = frames.Length,
            FingerprintDurationMilliseconds = 10_000
        };
        context.AddRange(batch, farTrack, item);
        await context.SaveChangesAsync();

        var service = new MusicImportGroupingService(context, Options.Create(new AudioFingerprintOptions()));
        await service.GroupBatchAsync(batch.Id);

        var group = await context.MusicImportReviewGroups.SingleAsync();
        Assert.Null(group.ExistingTrackId);
        Assert.Equal(MusicImportMatchKind.None, group.MatchKind);
    }

    [Fact]
    public async Task TrackService_UpdateTrack_ClearsArtistAndAlbumAndValidatesForeignKeys()
    {
        await using var context = CreateContext();
        var artist = new Artist { Name = "Artist A" };
        var album = new Album { Title = "Album A", Artist = artist };
        var track = new Track
        {
            Title = "Song A",
            FilePath = "external://song.flac",
            AudioStorageKind = AudioStorageKind.ExternalLibrary,
            Artist = artist,
            ArtistId = artist.Id,
            Album = album,
            AlbumId = album.Id
        };
        context.AddRange(artist, album, track);
        await context.SaveChangesAsync();

        var service = new TrackService(context, new StubStorageService(), new StorageDeletionQueue(context), NullLogger<TrackService>.Instance);

        await Assert.ThrowsAsync<DomainValidationException>(() =>
            service.UpdateTrackAsync(track.Id, new UpdateTrackRequest("   ", artist.Id, album.Id)));
        await Assert.ThrowsAsync<DomainValidationException>(() =>
            service.UpdateTrackAsync(track.Id, new UpdateTrackRequest("Song A", Guid.NewGuid(), album.Id)));
        await Assert.ThrowsAsync<DomainValidationException>(() =>
            service.UpdateTrackAsync(track.Id, new UpdateTrackRequest("Song A", artist.Id, Guid.NewGuid())));

        var updated = await service.UpdateTrackAsync(track.Id, new UpdateTrackRequest("Song B", null, null));
        Assert.NotNull(updated);
        Assert.Equal("Song B", updated.Title);
        Assert.Null(updated.Artist);
        Assert.Null(updated.Album);

        var stored = await context.Tracks.SingleAsync(t => t.Id == track.Id);
        Assert.Null(stored.ArtistId);
        Assert.Null(stored.AlbumId);
        Assert.True(stored.MetadataLocked);
    }

    private static FollowDbContext CreateContext() => new(
        new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options);

    private sealed class StubPasswordHasher : IPasswordHasher
    {
        public string HashPassword(string password) => password;
        public bool VerifyPassword(string password, string hashedPassword) => password == hashedPassword;
    }

    private sealed class StubStorageService : IStorageService
    {
        public Task<string> UploadFileAsync(Stream fileStream, string fileName, string contentType, string? folder = null) =>
            Task.FromResult($"{folder}/{fileName}");
        public Task WriteObjectAsync(string objectPath, Stream source, long length, string contentType, CancellationToken cancellationToken = default) =>
            Task.CompletedTask;
        public Task<StorageObjectMetadata?> GetObjectMetadataAsync(string filePath, CancellationToken cancellationToken = default) =>
            Task.FromResult<StorageObjectMetadata?>(null);
        public Task CopyRangeToAsync(string filePath, long offset, long length, Stream destination, CancellationToken cancellationToken = default) =>
            Task.CompletedTask;
        public Task<bool> DeleteFileAsync(string filePath) => Task.FromResult(true);
    }
}
