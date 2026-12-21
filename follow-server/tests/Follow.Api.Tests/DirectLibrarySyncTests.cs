using Follow.Api.Media;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging.Abstractions;

namespace Follow.Api.Tests;

public sealed class DirectLibrarySyncTests : IDisposable
{
    private readonly string _temp = Directory.CreateTempSubdirectory("follow-direct-test-").FullName;

    [Fact]
    public async Task RescanRenameAndRestore_PreserveIdAndNeverDeleteAudio()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music"));
        var audio = Path.Combine(source.FullName, "Demo.flac");
        await File.WriteAllBytesAsync(audio, [1, 2, 3, 4, 5]);
        var settings = new LibraryRuntimeSettings
        {
            Mode = LibraryModeKind.Direct, DirectRoot = source.FullName, ComputeSha256OnScan = true
        };
        await using var db = new FollowDbContext(new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString()).Options);
        var storage = new LocalFileStorageService(
            new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = Path.Combine(_temp, "data") },
            NullLogger<LocalFileStorageService>.Instance);
        var deletion = new StorageDeletionQueue(db);
        var sync = new DirectLibrarySyncService(db, settings, new FixedMetadata(),
            new EmbeddedTrackAssetWriter(storage), storage, deletion, new DirectLibrarySyncGate());

        Assert.Equal(1, (await sync.SyncAsync(LibrarySyncTrigger.Manual)).AddedTracks);
        var id = (await db.Tracks.SingleAsync()).Id;
        var playlist = new Playlist { Name = "Favorites" };
        db.Playlists.Add(playlist);
        db.PlaylistTracks.Add(new PlaylistTrack { PlaylistId = playlist.Id, TrackId = id });
        await db.SaveChangesAsync();
        Assert.Equal(0, (await sync.SyncAsync(LibrarySyncTrigger.Manual)).UpdatedTracks);

        var renamed = Path.Combine(source.FullName, "Renamed.flac");
        File.Move(audio, renamed);
        Assert.Equal(1, (await sync.SyncAsync(LibrarySyncTrigger.Manual)).MovedTracks);
        Assert.Equal(id, (await db.Tracks.SingleAsync()).Id);
        Assert.Equal(id, (await db.PlaylistTracks.SingleAsync()).TrackId);

        var resolver = new TrackMediaResolver(db, settings);
        var media = Assert.IsType<TrackAudioMedia>(await resolver.ResolveAudioAsync(id));
        Assert.Equal(renamed, media.FullFilePath);
        var request = new DefaultHttpContext();
        request.Request.Method = "GET";
        request.Request.Headers.Range = "bytes=1-2";
        request.Response.Body = new MemoryStream();
        await new LocalFileStreamResult(renamed, media.ContentType, media.ETag).ExecuteAsync(request);
        Assert.Equal(206, request.Response.StatusCode);
        Assert.Equal(new byte[] { 2, 3 }, ((MemoryStream)request.Response.Body).ToArray());

        var tracks = new TrackService(db, storage, deletion, NullLogger<TrackService>.Instance);
        await Assert.ThrowsAsync<DomainConflictException>(() => tracks.DeleteTrackAsync(id));
        File.Move(renamed, audio);
        File.Move(audio, Path.Combine(_temp, "paused.flac"));
        Assert.Equal(1, (await sync.SyncAsync(LibrarySyncTrigger.Manual)).MarkedMissingTracks);
        Assert.Null(await resolver.ResolveAudioAsync(id));
        File.Move(Path.Combine(_temp, "paused.flac"), renamed);
        Assert.Equal(1, (await sync.SyncAsync(LibrarySyncTrigger.Manual)).RestoredTracks);

        File.Move(renamed, Path.Combine(_temp, "paused.flac"));
        await sync.SyncAsync(LibrarySyncTrigger.Manual);
        File.Move(Path.Combine(_temp, "paused.flac"), renamed);
        Assert.True(await tracks.DeleteTrackAsync(id));
        Assert.True(File.Exists(renamed));
        Assert.Empty(await db.StorageDeletionJobs.ToListAsync());
    }

    [Fact]
    public async Task ManualTagsSurviveMoveAndRescanUntilExplicitOverwrite()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music"));
        var audio = Path.Combine(source.FullName, "Demo.flac");
        await File.WriteAllBytesAsync(audio, [1, 2, 3, 4, 5]);
        await using var db = MakeContext();
        var (sync, tracks) = MakeServices(db, source.FullName);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);
        var track = await db.Tracks.SingleAsync();
        var artist = new Artist { Name = "Manual artist" };
        var album = new Album { Title = "Manual album", Artist = artist };
        db.AddRange(artist, album);
        await db.SaveChangesAsync();

        var initial = await tracks.GetTrackByIdAsync(track.Id);
        await tracks.UpdateTrackAsync(track.Id, new UpdateTrackRequest("Manual title", artist.Id, album.Id));
        File.Move(audio, Path.Combine(source.FullName, "Moved.flac"));
        Assert.Equal(1, (await sync.SyncAsync(LibrarySyncTrigger.Manual)).MovedTracks);
        await sync.SyncAsync(LibrarySyncTrigger.Manual, fullRescan: true);
        Assert.Equal("Manual title", track.Title);
        Assert.Equal(artist.Id, track.ArtistId);
        Assert.Equal(album.Id, track.AlbumId);
        Assert.Equal(initial?.AudioVersion, (await tracks.GetTrackByIdAsync(track.Id))?.AudioVersion);

        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "Moved.flac"), [6, 7, 8]);
        await sync.SyncAsync(LibrarySyncTrigger.Manual, overwriteMetadata: true);
        track = await db.Tracks.AsNoTracking().SingleAsync();
        Assert.Equal("Demo", track.Title);
        Assert.NotEqual(artist.Id, track.ArtistId);
        Assert.NotEqual(album.Id, track.AlbumId);
        Assert.False(track.MetadataLocked);
        Assert.NotEqual(initial?.AudioVersion, (await tracks.GetTrackByIdAsync(track.Id))?.AudioVersion);
    }

    [Fact]
    public async Task PartialMountLossRequiresExplicitConfirmationAndReturnsFailureDetails()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music"));
        for (var index = 0; index < 20; index++)
            await File.WriteAllBytesAsync(Path.Combine(source.FullName, $"{index}.flac"), [(byte)index]);

        await using var db = MakeContext();
        var (sync, _) = MakeServices(db, source.FullName);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);
        for (var index = 0; index < 6; index++)
            File.Delete(Path.Combine(source.FullName, $"{index}.flac"));
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "broken.flac"), [1, 2, 3]);

        var failed = await sync.SyncAsync(LibrarySyncTrigger.Scheduled, confirmMissing: true);
        Assert.Equal("failed", failed.Status);
        Assert.True(failed.MissingCircuitBreakerTripped);
        Assert.Equal(15, failed.ScannedFiles);
        Assert.Equal("broken.flac", Assert.Single(failed.FileFailures!).RelativePath);
        Assert.Equal(0, await db.Tracks.CountAsync(track => track.MissingSince != null));

        var confirmed = await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);
        Assert.Equal(6, confirmed.MarkedMissingTracks);
        Assert.Equal(6, await db.Tracks.CountAsync(track => track.MissingSince != null));
        var historical = await sync.GetRunsAsync();
        Assert.Contains(historical.Runs, run => run.Id == failed.Id && run.FileFailures?.Count == 1);
    }

    private static FollowDbContext MakeContext() => new(new DbContextOptionsBuilder<FollowDbContext>()
        .UseInMemoryDatabase(Guid.NewGuid().ToString()).Options);

    private (DirectLibrarySyncService Sync, TrackService Tracks) MakeServices(
        FollowDbContext db,
        string source,
        IAudioMetadataExtractor? extractor = null)
    {
        var settings = new LibraryRuntimeSettings
        {
            Mode = LibraryModeKind.Direct, DirectRoot = source, ComputeSha256OnScan = true
        };
        var storage = new LocalFileStorageService(
            new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = Path.Combine(_temp, "data") },
            NullLogger<LocalFileStorageService>.Instance);
        var deletion = new StorageDeletionQueue(db);
        return (new DirectLibrarySyncService(db, settings, extractor ?? new FixedMetadata(),
            new EmbeddedTrackAssetWriter(storage), storage, deletion, new DirectLibrarySyncGate()),
            new TrackService(db, storage, deletion, NullLogger<TrackService>.Instance));
    }

    [Fact]
    public async Task Sidecar_UsesExtendedTimestampAndRejectsLinks()
    {
        var audio = Path.Combine(_temp, "song.flac");
        var lyrics = Path.Combine(_temp, "song.LRC");
        var utf16 = new System.Text.UnicodeEncoding(bigEndian: true, byteOrderMark: true);
        await File.WriteAllBytesAsync(lyrics,
            [.. utf16.GetPreamble(), .. utf16.GetBytes("[1:23:45]歌词")]);
        var found = await SidecarLyrics.ReadForAudioAsync(_temp, Path.GetFileName(audio), 1024, default);
        Assert.NotNull(found);
        Assert.True(found.IsSynced);
        Assert.Equal("[1:23:45]歌词", found.Content);

        File.Move(lyrics, Path.Combine(_temp, "target.txt"));
        File.CreateSymbolicLink(lyrics, Path.Combine(_temp, "target.txt"));
        Assert.Null(await SidecarLyrics.ReadForAudioAsync(_temp, "song.flac", 1024, default));
    }

    [Fact]
    public async Task MacOsHiddenFilesAndUnreadableSubdir_AreSkippedWithoutAbortingScan()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-mac"));
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "Valid.flac"), [1, 2, 3]);
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "._Valid.flac"), [0, 5, 22, 7]);
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, ".DS_Store"), [1]);
        var trashes = Directory.CreateDirectory(Path.Combine(source.FullName, ".Trashes"));
        await File.WriteAllBytesAsync(Path.Combine(trashes.FullName, "Deleted.flac"), [1, 2, 3]);

        var restricted = Directory.CreateDirectory(Path.Combine(source.FullName, "restricted"));
        var restrictedCreated = !OperatingSystem.IsWindows();
        if (restrictedCreated)
            File.SetUnixFileMode(restricted.FullName, UnixFileMode.None);

        try
        {
            await using var db = MakeContext();
            var (sync, _) = MakeServices(db, source.FullName);
            var run = await sync.SyncAsync(LibrarySyncTrigger.Manual);

            Assert.Equal("completed", run.Status);
            Assert.Equal(1, run.ScannedFiles);
            Assert.Equal(1, run.AddedTracks);
            Assert.Equal("Valid.flac", (await db.Tracks.SingleAsync()).ExternalRelativePath);
            if (restrictedCreated && Environment.UserName != "root")
            {
                Assert.Equal(1, run.FailedFiles);
                Assert.Contains(run.FileFailures!, failure => failure.RelativePath == "restricted");
            }
        }
        finally
        {
            if (restrictedCreated)
                File.SetUnixFileMode(restricted.FullName, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        }
    }

    [Fact]
    public async Task UnreadableSubdirectoryKeepsIndexedTrackAndCannotBeMatchedAsMoved()
    {
        if (OperatingSystem.IsWindows() || Environment.UserName == "root") return;
        var source = Directory.CreateDirectory(Path.Combine(_temp, "readable-root"));
        var restricted = source.CreateSubdirectory("restricted");
        await File.WriteAllBytesAsync(Path.Combine(restricted.FullName, "old.flac"), [1, 2, 3]);
        await using var db = MakeContext();
        var (sync, _) = MakeServices(db, source.FullName);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);
        var previousId = await db.Tracks.Select(track => track.Id).SingleAsync();
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "copy.flac"), [1, 2, 3]);

        File.SetUnixFileMode(restricted.FullName, UnixFileMode.None);
        try
        {
            var run = await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);
            Assert.Equal(1, run.FailedFiles);
            Assert.Equal(0, run.MarkedMissingTracks);
            Assert.Equal(0, run.MovedTracks);
            var track = await db.Tracks.AsNoTracking().SingleAsync(item => item.Id == previousId);
            Assert.Equal("restricted/old.flac", track.ExternalRelativePath);
            Assert.Null(track.MissingSince);
        }
        finally
        {
            File.SetUnixFileMode(restricted.FullName, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        }
    }

    [Fact]
    public async Task QueuedRunSurvivesWorkerRestartAndKeepsItsIdentityAndOptions()
    {
        var database = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString()).Options;
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-queue"));
        Guid id;
        await using (var first = new FollowDbContext(database))
        {
            var (sync, _) = MakeServices(first, source.FullName);
            var queued = await sync.EnqueueAsync(LibrarySyncTrigger.Manual, null,
                new TriggerLibrarySyncRequest(OverwriteMetadata: true, ConfirmMissing: true), default);
            id = queued.Id;
            Assert.Equal("queued", queued.Status);
            Assert.Null(queued.StartedAt);
        }
        await using var second = new FollowDbContext(database);
        var (worker, _) = MakeServices(second, source.FullName);
        await worker.RecoverInterruptedRunsAsync();
        Assert.True(await worker.ProcessNextQueuedAsync(default));
        var completed = Assert.IsType<LibrarySyncRunDto>(await worker.GetRunAsync(id, default));
        Assert.Equal("completed", completed.Status);
        Assert.True(completed.FullRescan);
        Assert.True(completed.ForceMissing);
        Assert.NotNull(completed.StartedAt);
        Assert.NotNull(completed.CompletedAt);
        Assert.False(await worker.ProcessNextQueuedAsync(default));
        Assert.Single(await second.LibrarySyncRuns.ToListAsync());
    }

    [Fact]
    public async Task RecoverInterruptedRuns_MarksRunningEntriesFailed()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-recover"));
        await using var db = MakeContext();
        db.LibrarySyncRuns.Add(new LibrarySyncRun
        {
            Trigger = LibrarySyncTrigger.Startup,
            Status = LibrarySyncStatus.Running,
            StartedAt = DateTime.UtcNow.AddMinutes(-10)
        });
        await db.SaveChangesAsync();

        var (sync, _) = MakeServices(db, source.FullName);
        Assert.Equal(1, await sync.RecoverInterruptedRunsAsync());
        var recovered = await db.LibrarySyncRuns.SingleAsync();
        Assert.Equal(LibrarySyncStatus.Failed, recovered.Status);
        Assert.NotNull(recovered.CompletedAt);
    }

    [Fact]
    public async Task CompilationAlbum_UsesAlbumArtistDeduplicatesCoversOrdersByTrackNumberAndProtectsSharedCover()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-album"));
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "b-track2.flac"), [1, 2, 3]);
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "a-track1.flac"), [4, 5, 6]);

        var coverBytes = new byte[] { 0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4 };
        var metadata = new MapMetadata(new Dictionary<string, AudioMetadata>
        {
            ["b-track2.flac"] = new AudioMetadata("Second Song", "Singer B", "OST Collection", 200, 900, "flac",
                coverBytes, "image/jpeg", Container: "flac", AlbumArtist: "Various Artists", TrackNumber: 2, DiscNumber: 1, Year: 2024),
            ["a-track1.flac"] = new AudioMetadata("First Song", "Singer A", "OST Collection", 180, 900, "flac",
                coverBytes, "image/jpeg", Container: "flac", AlbumArtist: "Various Artists", TrackNumber: 1, DiscNumber: 1, Year: 2024)
        });

        await using var db = MakeContext();
        var settings = new LibraryRuntimeSettings { Mode = LibraryModeKind.Direct, DirectRoot = source.FullName, ComputeSha256OnScan = true };
        var storage = new LocalFileStorageService(
            new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = Path.Combine(_temp, "data-album") },
            NullLogger<LocalFileStorageService>.Instance);
        var deletion = new StorageDeletionQueue(db);
        var sync = new DirectLibrarySyncService(db, settings, metadata, new EmbeddedTrackAssetWriter(storage), storage, deletion, new DirectLibrarySyncGate());
        var trackService = new TrackService(db, storage, deletion, NullLogger<TrackService>.Instance);
        var albumService = new AlbumService(db, storage, deletion, NullLogger<AlbumService>.Instance);

        var run = await sync.SyncAsync(LibrarySyncTrigger.Manual);
        Assert.Equal("completed", run.Status);
        Assert.Equal(2, run.AddedTracks);

        var album = await db.Albums.Include(a => a.Artist).SingleAsync();
        Assert.Equal("OST Collection", album.Title);
        Assert.Equal("Various Artists", album.Artist?.Name);
        Assert.Equal(2024, album.Year);
        Assert.NotNull(album.CoverUrl);

        var (orderedTracks, total) = await trackService.GetTracksAsync(albumId: album.Id);
        Assert.Equal(2, total);
        Assert.Equal(["First Song", "Second Song"], orderedTracks.Select(t => t.Title).ToArray());
        Assert.Equal(orderedTracks[0].CoverUrl, orderedTracks[1].CoverUrl);
        Assert.Equal(album.CoverUrl, orderedTracks[0].CoverUrl);

        var albums = await albumService.GetAlbumsAsync();
        Assert.Equal(album.CoverUrl, Assert.Single(albums).CoverUrl);

        // Removing one missing track must NOT enqueue deletion of the cover still shared by the other track & album.
        File.Delete(Path.Combine(source.FullName, "a-track1.flac"));
        await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);
        Assert.True(await trackService.DeleteTrackAsync(orderedTracks[0].Id));
        Assert.Empty(await db.StorageDeletionJobs.ToListAsync());
    }

    [Fact]
    public async Task FolderCoverNfdLyricsPurgeMissingAndUnlockMetadata_WorkEndToEnd()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-mac-full"));
        var albumDir = source.CreateSubdirectory("AlbumOne");
        // NFD filename ("Café" decomposed: e + U+0301) paired with NFC sidecar .lrc
        var nfdStem = "Cafe\u0301";
        var nfcStem = "Caf\u00E9";
        await File.WriteAllBytesAsync(Path.Combine(albumDir.FullName, $"{nfdStem}.flac"), [1, 2, 3, 4]);
        await File.WriteAllTextAsync(Path.Combine(albumDir.FullName, $"{nfcStem}.lrc"), "[00:01.00]Bonjour");
        await File.WriteAllBytesAsync(Path.Combine(albumDir.FullName, "cover.jpg"), [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);

        await using var db = MakeContext();
        var (sync, tracks) = MakeServices(db, source.FullName);
        var run = await sync.SyncAsync(LibrarySyncTrigger.Manual);

        Assert.Equal("completed", run.Status);
        Assert.Equal(1, run.AddedTracks);
        var track = await db.Tracks.SingleAsync();
        Assert.NotNull(track.CoverUrl);

        // NFD audio matches NFC sidecar .lrc
        var sidecar = await SidecarLyrics.ReadForAudioAsync(source.FullName, track.ExternalRelativePath, 1024, default);
        Assert.NotNull(sidecar);
        Assert.Equal("[00:01.00]Bonjour", sidecar!.Content);

        // Edit locks metadata, unlock clears lock
        await tracks.UpdateTrackAsync(track.Id, new UpdateTrackRequest("Custom Title", track.ArtistId, track.AlbumId));
        Assert.True((await tracks.GetTrackByIdAsync(track.Id))!.MetadataLocked);
        Assert.True(await tracks.UnlockTrackMetadataAsync(track.Id));
        Assert.False((await tracks.GetTrackByIdAsync(track.Id))!.MetadataLocked);

        // Batch lookup returns track
        var batch = await tracks.GetTracksByIdsAsync([track.Id]);
        Assert.Single(batch);
        Assert.Equal(track.Id, batch[0].Id);

        // Delete file -> sync -> onlyMissing filter -> PurgeMissingDirectTracksAsync
        File.Delete(Path.Combine(albumDir.FullName, $"{nfdStem}.flac"));
        await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);
        var (missingList, missingCount) = await tracks.GetTracksAsync(onlyMissing: true);
        Assert.Equal(1, missingCount);
        Assert.Single(missingList);
        Assert.Equal(1, await tracks.PurgeMissingDirectTracksAsync());
        Assert.Empty(await db.Tracks.ToListAsync());
    }

    [Fact]
    public async Task PurgeMissingDirectTracks_EnqueuesSharedCoverOnceWhenAllTracksPurged()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-shared-purge"));
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "track1.flac"), [1, 2, 3]);
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "track2.flac"), [4, 5, 6]);
        byte[] sharedCover = [0xFF, 0xD8, 0xFF, 0xE0, 0x11, 0x22, 0x33];

        await using var db = MakeContext();
        var extractor = new MapMetadata(new Dictionary<string, AudioMetadata>
        {
            ["track1.flac"] = new("Track 1", "Artist", null, 180, 900, "flac", sharedCover, "image/jpeg", Container: "flac"),
            ["track2.flac"] = new("Track 2", "Artist", null, 200, 900, "flac", sharedCover, "image/jpeg", Container: "flac")
        });
        var (sync, tracks) = MakeServices(db, source.FullName, extractor);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        var synced = await db.Tracks.ToListAsync();
        Assert.Equal(2, synced.Count);
        Assert.NotNull(synced[0].CoverUrl);
        Assert.Equal(synced[0].CoverUrl, synced[1].CoverUrl);
        var sharedCoverPath = synced[0].CoverUrl!;

        File.Delete(Path.Combine(source.FullName, "track1.flac"));
        File.Delete(Path.Combine(source.FullName, "track2.flac"));
        await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);

        Assert.Equal(2, await tracks.PurgeMissingDirectTracksAsync());
        Assert.Empty(await db.Tracks.ToListAsync());
        var deletionJobs = await db.StorageDeletionJobs.ToListAsync();
        Assert.Single(deletionJobs);
        Assert.Equal(sharedCoverPath, deletionJobs[0].ObjectPath);
    }

    [Fact]
    public async Task SyncAsync_OverwriteMetadata_EnqueuesOldSharedCoverAfterBatchCommit()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-shared-overwrite"));
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "track1.flac"), [1, 2, 3]);
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "track2.flac"), [4, 5, 6]);
        byte[] coverV1 = [0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03];
        byte[] coverV2 = [0xFF, 0xD8, 0xFF, 0xE0, 0x09, 0x08, 0x07];

        await using var db = MakeContext();
        var metadata = new Dictionary<string, AudioMetadata>
        {
            ["track1.flac"] = new("Track 1", "Artist", "Album", 180, 900, "flac", coverV1, "image/jpeg", Container: "flac"),
            ["track2.flac"] = new("Track 2", "Artist", "Album", 200, 900, "flac", coverV1, "image/jpeg", Container: "flac")
        };
        var (sync, _) = MakeServices(db, source.FullName, new MapMetadata(metadata));
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        var oldCover = (await db.Tracks.FirstAsync()).CoverUrl!;
        Assert.Equal(oldCover, (await db.Albums.SingleAsync()).CoverUrl);

        metadata["track1.flac"] = new("Track 1", "Artist", "Album", 180, 900, "flac", coverV2, "image/jpeg", Container: "flac");
        metadata["track2.flac"] = new("Track 2", "Artist", "Album", 200, 900, "flac", coverV2, "image/jpeg", Container: "flac");

        await sync.SyncAsync(LibrarySyncTrigger.Manual, overwriteMetadata: true);

        var newCovers = await db.Tracks.Select(t => t.CoverUrl).Distinct().ToListAsync();
        Assert.Single(newCovers);
        Assert.NotEqual(oldCover, newCovers[0]);
        Assert.Equal(newCovers[0], (await db.Albums.SingleAsync()).CoverUrl);
        var deletionJobs = await db.StorageDeletionJobs.ToListAsync();
        Assert.Contains(deletionJobs, job => job.ObjectPath == oldCover);
    }

    [Fact]
    public async Task SyncAsync_SanitizesNulCharactersInMetadata()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-nul-tags"));
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "nul.flac"), [1, 2, 3]);

        await using var db = MakeContext();
        var extractor = new MapMetadata(new Dictionary<string, AudioMetadata>
        {
            ["nul.flac"] = new("Title\0WithNul", "Artist\0Name", "Album\0Title", 120, 900, "flac", Container: "flac")
        });
        var (sync, _) = MakeServices(db, source.FullName, extractor);
        var run = await sync.SyncAsync(LibrarySyncTrigger.Manual);

        Assert.Equal("completed", run.Status);
        var track = await db.Tracks.Include(t => t.Artist).Include(t => t.Album).SingleAsync();
        Assert.Equal("TitleWithNul", track.Title);
        Assert.Equal("ArtistName", track.Artist?.Name);
        Assert.Equal("AlbumTitle", track.Album?.Title);
    }

    public void Dispose() => Directory.Delete(_temp, recursive: true);

    private sealed class FixedMetadata : IAudioMetadataExtractor
    {
        public Task<AudioMetadata> ExtractAsync(Stream source, string fileName, CancellationToken cancellationToken) =>
            fileName == "broken.flac" ? throw new IOException("Test read error") : Task.FromResult(new AudioMetadata("Demo", "Artist", "Album", 30, 800, "flac", Container: "flac"));
    }

    private sealed class MapMetadata(Dictionary<string, AudioMetadata> items) : IAudioMetadataExtractor
    {
        public Task<AudioMetadata> ExtractAsync(Stream source, string fileName, CancellationToken cancellationToken) =>
            Task.FromResult(items[fileName]);
    }
}
