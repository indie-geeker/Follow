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
        // The folder is now empty, which is only accepted as a deletion once confirmed.
        Assert.Equal(1, (await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true)).MarkedMissingTracks);
        Assert.Null(await resolver.ResolveAudioAsync(id));
        File.Move(Path.Combine(_temp, "paused.flac"), renamed);
        Assert.Equal(1, (await sync.SyncAsync(LibrarySyncTrigger.Manual)).RestoredTracks);

        File.Move(renamed, Path.Combine(_temp, "paused.flac"));
        await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);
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
            new TrackService(db, storage, deletion, NullLogger<TrackService>.Instance, settings));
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

        var (orderedTracks, total) = await trackService.GetTracksAsync(new() { AlbumId = album.Id });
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
        var (missingList, missingCount) = await tracks.GetTracksAsync(new() { OnlyMissing = true });
        Assert.Equal(1, missingCount);
        Assert.Single(missingList);
        Assert.Equal(1, (await tracks.PurgeMissingDirectTracksAsync()).DeletedCount);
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

        Assert.Equal(2, (await tracks.PurgeMissingDirectTracksAsync()).DeletedCount);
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

    [Fact]
    public async Task UnlockTrackMetadata_ClearsExternalFileModifiedAt_SoIncrementalSyncReReadsTags()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-unlock"));
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "song.flac"), [1, 2, 3]);

        await using var db = MakeContext();
        var metadata = new Dictionary<string, AudioMetadata>
        {
            ["song.flac"] = new("Original Title", "Artist", "Album", 180, 900, "flac", Container: "flac")
        };
        var (sync, tracks) = MakeServices(db, source.FullName, new MapMetadata(metadata));
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        var track = await db.Tracks.SingleAsync();
        await tracks.UpdateTrackAsync(track.Id, new UpdateTrackRequest("Manual Override", null, null));
        Assert.True((await db.Tracks.SingleAsync()).MetadataLocked);

        Assert.True(await tracks.UnlockTrackMetadataAsync(track.Id));
        var unlocked = await db.Tracks.SingleAsync();
        Assert.False(unlocked.MetadataLocked);
        Assert.Null(unlocked.ExternalFileModifiedAt);

        // Next incremental sync (without fullRescan or overwriteMetadata) re-reads file tags.
        var run = await sync.SyncAsync(LibrarySyncTrigger.Manual);
        Assert.Equal("completed", run.Status);
        Assert.Equal("Original Title", (await db.Tracks.SingleAsync()).Title);
    }

    [Fact]
    public async Task PurgeMissingDirectTracks_PrunesOrphanAlbumAndArtistAndEnqueuesSharedCover()
    {
        var source = Directory.CreateDirectory(Path.Combine(_temp, "music-orphan-prune"));
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "track1.flac"), [1, 2, 3]);
        byte[] pngBytesWithWrongMime = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00];

        await using var db = MakeContext();
        var metadata = new Dictionary<string, AudioMetadata>
        {
            ["track1.flac"] = new(
                "Track 1",
                "Solo Artist",
                "Solo Album",
                180,
                900,
                "flac",
                pngBytesWithWrongMime,
                "image/jpeg",
                Container: "flac",
                PlainLyrics: "Plain embedded lyric line")
        };
        var (sync, tracks) = MakeServices(db, source.FullName, new MapMetadata(metadata));
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        var synced = await db.Tracks.SingleAsync();
        Assert.NotNull(synced.CoverUrl);
        Assert.EndsWith(".png", synced.CoverUrl);
        Assert.NotNull(synced.LyricsUrl);
        Assert.Equal("plain", synced.LyricsFormat);
        Assert.Single(await db.Albums.ToListAsync());
        Assert.Single(await db.Artists.ToListAsync());

        File.Delete(Path.Combine(source.FullName, "track1.flac"));
        await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);

        Assert.Equal(1, (await tracks.PurgeMissingDirectTracksAsync()).DeletedCount);
        Assert.Empty(await db.Tracks.ToListAsync());
        Assert.Empty(await db.Albums.ToListAsync());
        Assert.Empty(await db.Artists.ToListAsync());
        var deletionJobs = await db.StorageDeletionJobs.Select(j => j.ObjectPath).ToListAsync();
        Assert.Contains(synced.CoverUrl!, deletionJobs);
        Assert.Contains(synced.LyricsUrl!, deletionJobs);
    }

    private static AudioMetadata Tags(string title, string artist, string? album, string? albumArtist = null) =>
        new(title, artist, album, 30, 800, "flac", Container: "flac", AlbumArtist: albumArtist);

    private static readonly byte[] PngCover = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3];

    private DirectoryInfo MakeLibrary(string name, params string[] files)
    {
        var root = Directory.CreateDirectory(Path.Combine(_temp, name));
        foreach (var file in files)
        {
            var path = Path.Combine(root.FullName, file);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllBytes(path, System.Text.Encoding.UTF8.GetBytes(file));
        }
        return root;
    }

    [Theory]
    [InlineData(1)]
    [InlineData(9)]
    public async Task EmptyMount_IsOfflineAndNeverMarksTracksMissingWithoutConfirmation(int trackCount)
    {
        var files = Enumerable.Range(0, trackCount).Select(index => $"{index}.flac").ToArray();
        var source = MakeLibrary("empty-mount", files);
        await using var db = MakeContext();
        var (sync, tracks) = MakeServices(db, source.FullName);
        var settings = new LibraryRuntimeSettings { Mode = LibraryModeKind.Direct, DirectRoot = source.FullName };
        Assert.True(await DirectLibrarySource.IsOnlineAsync(db, settings));
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        foreach (var file in source.GetFiles()) file.Delete();
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, ".DS_Store"), [1]);

        Assert.False(await DirectLibrarySource.IsOnlineAsync(db, settings));
        var status = await sync.GetStatusAsync();
        Assert.Equal("empty", status.SourceState);
        Assert.False(status.SourceAvailable);

        var run = await sync.SyncAsync(LibrarySyncTrigger.Scheduled);
        Assert.Equal("failed", run.Status);
        Assert.True(run.MissingCircuitBreakerTripped);
        Assert.Equal(trackCount, run.PendingMissingTracks);
        Assert.Equal(files, run.PendingMissingPaths);
        Assert.Equal(0, await db.Tracks.CountAsync(track => track.MissingSince != null));
        await Assert.ThrowsAsync<DomainConflictException>(() => tracks.PurgeMissingDirectTracksAsync());

        // Emptying the library on purpose still works once confirmed.
        Assert.Equal(trackCount, (await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true)).MarkedMissingTracks);
        Assert.Equal("available", (await sync.GetStatusAsync()).SourceState);
    }

    [Fact]
    public async Task Purge_DeletesOnlyTracksWhoseFilesAreConfirmedGone()
    {
        if (OperatingSystem.IsWindows() || Environment.UserName == "root") return;
        var source = MakeLibrary("purge", "keep.flac", "back.flac", "gone.flac", "locked/hidden.flac");
        await using var db = MakeContext();
        var (sync, tracks) = MakeServices(db, source.FullName);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);
        var away = Path.Combine(_temp, "away.flac");
        File.Move(Path.Combine(source.FullName, "back.flac"), away);
        File.Delete(Path.Combine(source.FullName, "gone.flac"));
        await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);
        var hidden = await db.Tracks.SingleAsync(track => track.ExternalRelativePath == "locked/hidden.flac");
        hidden.MissingSince = DateTime.UtcNow;
        await db.SaveChangesAsync();
        File.Move(away, Path.Combine(source.FullName, "back.flac"));

        var locked = Path.Combine(source.FullName, "locked");
        File.SetUnixFileMode(locked, UnixFileMode.None);
        try
        {
            var result = await tracks.PurgeMissingDirectTracksAsync();
            Assert.Equal(1, result.DeletedCount);
            Assert.Equal(2, result.KeptCount);
        }
        finally
        {
            File.SetUnixFileMode(locked, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        }
        Assert.Equal(["back.flac", "keep.flac", "locked/hidden.flac"],
            await db.Tracks.Select(track => track.ExternalRelativePath!).OrderBy(path => path).ToArrayAsync());
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Resolver_ReportsAnOfflineLibrarySeparatelyFromADeletedFile(bool leavesEmptyMount)
    {
        var source = MakeLibrary("resolver", "a.flac", "b.flac");
        await using var db = MakeContext();
        var (sync, _) = MakeServices(db, source.FullName);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);
        var id = (await db.Tracks.AsNoTracking().SingleAsync(track => track.ExternalRelativePath == "a.flac")).Id;
        var resolver = new TrackMediaResolver(db,
            new LibraryRuntimeSettings { Mode = LibraryModeKind.Direct, DirectRoot = source.FullName });

        File.Delete(Path.Combine(source.FullName, "a.flac"));
        Assert.Null(await resolver.ResolveAudioAsync(id));

        Directory.Move(source.FullName, source.FullName + "-ejected");
        if (leavesEmptyMount) Directory.CreateDirectory(source.FullName);
        await Assert.ThrowsAsync<LibraryOfflineException>(() => resolver.ResolveAudioAsync(id));
    }

    [Fact]
    public async Task UnreadableEntries_KeepTheirTracksAndAreReported()
    {
        if (OperatingSystem.IsWindows() || Environment.UserName == "root") return;
        var source = MakeLibrary("unreadable-entries", "ok.flac", "album/song.flac");
        await using var db = MakeContext();
        var (sync, _) = MakeServices(db, source.FullName);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        // Readable but not searchable: names are listed while reading each file's details fails.
        var album = Path.Combine(source.FullName, "album");
        File.SetUnixFileMode(album, UnixFileMode.UserRead);
        try
        {
            var run = await sync.SyncAsync(LibrarySyncTrigger.Manual, confirmMissing: true);
            Assert.Equal(0, run.MarkedMissingTracks);
            // Linux fails on each file, macOS already on listing the folder.
            Assert.Contains(run.FileFailures!, failure => failure.RelativePath is "album" or "album/song.flac");
        }
        finally
        {
            File.SetUnixFileMode(album, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        }
    }

    [Fact]
    public async Task IgnoredFiles_AreGroupedByReasonWithMusicFirst()
    {
        var source = MakeLibrary("ignored", "ok.flac", "a.ape", "b.WMA", "disc.cue", "cover.jpg", "ok.lrc", "notes.txt", ".DS_Store");
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "empty.mp3"), []);
        await using var db = MakeContext();
        var (sync, _) = MakeServices(db, source.FullName);
        var run = await sync.SyncAsync(LibrarySyncTrigger.Manual);

        Assert.Equal(8, run.IgnoredFiles);
        Assert.Equal(8, run.IgnoredGroups!.Sum(group => group.Count));
        var unsupported = run.IgnoredGroups![0];
        Assert.True(unsupported.NeedsAttention);
        Assert.Equal(["a.ape", "b.WMA"], unsupported.Samples.Order(StringComparer.Ordinal));
        Assert.Equal(["disc.cue", "empty.mp3"], run.IgnoredGroups
            .Where(group => group.NeedsAttention).Skip(1).SelectMany(group => group.Samples).Order());
        Assert.Equal(run.IgnoredGroups!.Count, (await sync.GetRunAsync(run.Id, default))!.IgnoredGroups!.Count);
    }

    [Fact]
    public async Task Retagging_RemovesTheAlbumAndArtistLeftEmpty()
    {
        var source = MakeLibrary("retag", "a.flac");
        var tags = new Dictionary<string, AudioMetadata> { ["a.flac"] = Tags("T", "Old Artist", "Old Album") };
        await using var db = MakeContext();
        var (sync, _) = MakeServices(db, source.FullName, new MapMetadata(tags));
        db.Albums.Add(new Album { Title = "Prepared by hand" });
        await db.SaveChangesAsync();
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        tags["a.flac"] = Tags("T", "New Artist", "New Album");
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "a.flac"), [1, 2]);
        await sync.SyncAsync(LibrarySyncTrigger.Scheduled);

        Assert.Equal(["New Album", "Prepared by hand"], await db.Albums.Select(album => album.Title).OrderBy(title => title).ToArrayAsync());
        Assert.Equal("New Artist", (await db.Artists.AsNoTracking().SingleAsync()).Name);
    }

    [Fact]
    public async Task FolderCover_AddedOrReplacedLaterIsPickedUpWithoutAFullRescan()
    {
        var source = MakeLibrary("cover-later", "a.flac");
        await using var db = MakeContext();
        var (sync, _) = MakeServices(db, source.FullName);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);
        var cover = Path.Combine(source.FullName, "cover.png");

        await File.WriteAllBytesAsync(cover, PngCover);
        Assert.Equal(1, (await sync.SyncAsync(LibrarySyncTrigger.Scheduled)).UpdatedTracks);
        var first = await db.Tracks.AsNoTracking().SingleAsync();
        Assert.NotNull(first.CoverUrl);
        Assert.Equal("folder", first.CoverSource);
        Assert.NotNull(first.ContentSha256);
        Assert.Equal(first.CoverUrl, (await db.Albums.AsNoTracking().SingleAsync()).CoverUrl);

        Assert.Equal(0, (await sync.SyncAsync(LibrarySyncTrigger.Scheduled)).UpdatedTracks);

        await File.WriteAllBytesAsync(cover, [.. PngCover, 4]);
        await sync.SyncAsync(LibrarySyncTrigger.Scheduled);
        var second = await db.Tracks.AsNoTracking().SingleAsync();
        Assert.NotEqual(first.CoverUrl, second.CoverUrl);
        Assert.Equal(second.CoverUrl, (await db.Albums.AsNoTracking().SingleAsync()).CoverUrl);
        Assert.Contains(await db.StorageDeletionJobs.ToListAsync(), job => job.ObjectPath == first.CoverUrl);
    }

    [Fact]
    public async Task ManualCover_SurvivesFileAndFolderChangesUntilExplicitOverwrite()
    {
        var source = MakeLibrary("cover-manual", "a.flac");
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "cover.png"), PngCover);
        await using var db = MakeContext();
        var (sync, tracks) = MakeServices(db, source.FullName);
        await sync.SyncAsync(LibrarySyncTrigger.Manual);
        var id = (await db.Tracks.AsNoTracking().SingleAsync()).Id;
        var manual = await tracks.UploadTrackCoverAsync(id, new MemoryStream([.. PngCover, 9]), "m.png", "image/png");

        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "a.flac"), [1, 2]);
        await File.WriteAllBytesAsync(Path.Combine(source.FullName, "cover.png"), [.. PngCover, 5]);
        await sync.SyncAsync(LibrarySyncTrigger.Scheduled);
        await sync.SyncAsync(LibrarySyncTrigger.Manual, fullRescan: true);
        Assert.Equal(manual, (await db.Tracks.AsNoTracking().SingleAsync()).CoverUrl);

        await sync.SyncAsync(LibrarySyncTrigger.Manual, overwriteMetadata: true);
        var overwritten = await db.Tracks.AsNoTracking().SingleAsync();
        Assert.NotEqual(manual, overwritten.CoverUrl);
        Assert.Equal("folder", overwritten.CoverSource);
    }

    [Fact]
    public async Task UntaggedAlbumFolder_StaysOneAlbumAndKeepsItsIdWhenAFileChanges()
    {
        var source = MakeLibrary("guest", "叶惠美/1.flac", "叶惠美/2.flac", "叶惠美/3.flac", "原声带/a.flac", "原声带/b.flac");
        var tags = new Dictionary<string, AudioMetadata>
        {
            ["1.flac"] = Tags("东风破", "周杰伦/费玉清", "叶惠美"),
            ["2.flac"] = Tags("晴天", "周杰伦", "叶惠美"),
            ["3.flac"] = Tags("梯田", "周杰伦 feat. 某人", "叶惠美"),
            ["a.flac"] = Tags("One", "Singer A", "OST"),
            ["b.flac"] = Tags("Two", "Singer B", "OST")
        };
        await using var db = MakeContext();
        var (sync, tracks) = MakeServices(db, source.FullName, new MapMetadata(tags));
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        var albums = await db.Albums.AsNoTracking().Include(album => album.Artist).OrderBy(album => album.Title).ToListAsync();
        Assert.Equal([("OST", "群星"), ("叶惠美", "周杰伦")], albums.Select(album => (album.Title, album.Artist!.Name)));

        // The album artist's page lists guest tracks as well.
        var jay = albums[1].Artist!.Id;
        Assert.Equal(3, (await tracks.GetTracksAsync(new() { ArtistId = jay })).TotalCount);

        foreach (var changed in new[] { "叶惠美/1.flac", "原声带/a.flac" })
            await File.WriteAllBytesAsync(Path.Combine(source.FullName, changed), [1, 2, 3, 4]);
        await sync.SyncAsync(LibrarySyncTrigger.Scheduled);
        Assert.Equal(albums.Select(album => album.Id).Order(),
            (await db.Albums.AsNoTracking().Select(album => album.Id).ToListAsync()).Order());
    }

    [Fact]
    public async Task AlbumGrouping_LeavesUnrelatedAlbumsAndHandEditsAlone()
    {
        var source = MakeLibrary("flat", "abba.flac", "queen.flac", "other.flac", "tagged/x.flac", "tagged/y.flac");
        var tags = new Dictionary<string, AudioMetadata>
        {
            ["abba.flac"] = Tags("Waterloo", "ABBA", "Greatest Hits"),
            ["queen.flac"] = Tags("Bohemian Rhapsody", "Queen", "Greatest Hits"),
            ["other.flac"] = Tags("Song", "Someone", "Another Album"),
            ["x.flac"] = Tags("X", "Singer X", "Collection", "Label"),
            ["y.flac"] = Tags("Y", "Singer Y", "Collection")
        };
        await using var db = MakeContext();
        var (sync, tracks) = MakeServices(db, source.FullName, new MapMetadata(tags));
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        Assert.Equal(2, await db.Albums.CountAsync(album => album.Title == "Greatest Hits"));
        var collection = await db.Albums.AsNoTracking().Include(album => album.Artist).SingleAsync(album => album.Title == "Collection");
        Assert.Equal("Label", collection.Artist!.Name);

        var y = await db.Tracks.AsNoTracking().SingleAsync(track => track.Title == "Y");
        var mine = new Album { Title = "Collection" };
        db.Albums.Add(mine);
        await db.SaveChangesAsync();
        await tracks.UpdateTrackAsync(y.Id, new UpdateTrackRequest("Y", y.ArtistId, mine.Id));
        await sync.SyncAsync(LibrarySyncTrigger.Manual, fullRescan: true);
        Assert.Equal(mine.Id, (await db.Tracks.AsNoTracking().SingleAsync(track => track.Id == y.Id)).AlbumId);
    }

    [Fact]
    public async Task ArtistTrackCount_IncludesAlbumsTheyOwnWithoutCountingTwice()
    {
        var source = MakeLibrary("album-artist", "1.flac", "2.flac");
        await using var db = MakeContext();
        var (sync, tracks) = MakeServices(db, source.FullName, new MapMetadata(new()
        {
            ["1.flac"] = Tags("One", "Performer", "OST", "Album Artist"),
            ["2.flac"] = Tags("Two", "Album Artist", "OST", "Album Artist")
        }));
        await sync.SyncAsync(LibrarySyncTrigger.Manual);

        var storage = new LocalFileStorageService(
            new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = Path.Combine(_temp, "data") },
            NullLogger<LocalFileStorageService>.Instance);
        var artists = await new ArtistService(db, storage, new StorageDeletionQueue(db), NullLogger<ArtistService>.Instance).GetArtistsAsync();
        Assert.Equal([("Album Artist", 2), ("Performer", 1)], artists.Select(artist => (artist.Name, artist.TrackCount)));
        Assert.Equal(2, (await tracks.GetTracksAsync(new() { ArtistId = artists[0].Id })).TotalCount);
    }

    [Fact]
    public void Migrations_MatchTheCurrentModel()
    {
        using var db = new FollowDbContext(new DbContextOptionsBuilder<FollowDbContext>()
            .UseNpgsql("Host=127.0.0.1;Database=model-check-only").Options);
        Assert.False(db.Database.HasPendingModelChanges());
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
