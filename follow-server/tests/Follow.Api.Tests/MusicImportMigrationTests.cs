using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Follow.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using Microsoft.Extensions.Logging.Abstractions;
using Npgsql;

namespace Follow.Api.Tests;

[Trait("Category", "Integration")]
public class MusicImportMigrationTests
{
    private const string PriorMigration = "20260727061608_AddMusicLibraryInitialization";

    [Fact]
    public async Task EmptyDatabase_MigratesToLatestReviewSchema()
    {
        await WithDisposableDatabaseAsync(async connectionString =>
        {
            await using var context = CreateContext(connectionString);
            await context.Database.MigrateAsync();

            var migrations = (await context.Database.GetAppliedMigrationsAsync()).ToArray();
            Assert.Contains(migrations, migration => migration.EndsWith("_AddMusicFolderUploads", StringComparison.Ordinal));
            Assert.Contains(migrations, migration => migration.EndsWith("_AddDirectLibraryMode", StringComparison.Ordinal));
            Assert.Contains(migrations, migration => migration.EndsWith("_AddTrackLyricsMetadata", StringComparison.Ordinal));
            Assert.Contains(migrations, migration => migration.EndsWith("_ProtectDirectSyncAndTrackRevisionAudit", StringComparison.Ordinal));
            Assert.Contains(migrations, migration => migration.EndsWith("_AddCatalogMetadataAndIndexes", StringComparison.Ordinal));
            Assert.Contains(migrations, migration => migration.EndsWith("_ProtectImportReplacementAndQueueLibrarySync", StringComparison.Ordinal));
            Assert.False(context.Database.HasPendingModelChanges());

            await using var connection = new NpgsqlConnection(connectionString);
            await connection.OpenAsync();
            await using var command = new NpgsqlCommand("""
                SELECT
                    to_regclass('public."MusicImportReviewGroups"') IS NOT NULL,
                    to_regclass('public."TrackAudioRevisions"') IS NOT NULL,
                    to_regclass('public."MusicImportFolderUploads"') IS NOT NULL,
                    to_regclass('public."MusicImportUploadFiles"') IS NOT NULL,
                    to_regclass('public."MusicImportUploadParts"') IS NOT NULL,
                    EXISTS (
                        SELECT 1 FROM information_schema.columns
                        WHERE table_schema = 'public'
                          AND table_name = 'Tracks'
                          AND column_name = 'FingerprintPayload')
                """, connection);
            await using var reader = await command.ExecuteReaderAsync();
            Assert.True(await reader.ReadAsync());
            Assert.True(reader.GetBoolean(0));
            Assert.True(reader.GetBoolean(1));
            Assert.True(reader.GetBoolean(2));
            Assert.True(reader.GetBoolean(3));
            Assert.True(reader.GetBoolean(4));
            Assert.True(reader.GetBoolean(5));
        });
    }

    [Fact]
    public async Task DirectSync_PersistsOneQueuedRunAndProcessesItWithAFreshContext()
    {
        await WithDisposableDatabaseAsync(async connectionString =>
        {
            using var source = new TemporaryDirectory();
            using var assets = new TemporaryDirectory();
            await using (var migration = CreateContext(connectionString))
                await migration.Database.MigrateAsync();

            DirectLibrarySyncService CreateSync(FollowDbContext context)
            {
                var settings = new LibraryRuntimeSettings { Mode = LibraryModeKind.Direct, DirectRoot = source.Path };
                var storage = new LocalFileStorageService(
                    new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = assets.Path },
                    NullLogger<LocalFileStorageService>.Instance);
                return new DirectLibrarySyncService(context, settings, new TagLibAudioMetadataExtractor(),
                    new EmbeddedTrackAssetWriter(storage), storage, new StorageDeletionQueue(context), new DirectLibrarySyncGate());
            }

            async Task<LibrarySyncRunDto?> SubmitAsync()
            {
                await using var context = CreateContext(connectionString);
                try
                {
                    return await CreateSync(context).EnqueueAsync(LibrarySyncTrigger.Manual, null,
                        new TriggerLibrarySyncRequest(FullRescan: true), default);
                }
                catch (DomainConflictException)
                {
                    return null;
                }
            }

            var submitted = await Task.WhenAll(SubmitAsync(), SubmitAsync());
            var queued = Assert.Single(submitted.OfType<LibrarySyncRunDto>());
            Assert.Equal("queued", queued.Status);
            await using var workerContext = CreateContext(connectionString);
            var worker = CreateSync(workerContext);
            Assert.Equal(0, await worker.RecoverInterruptedRunsAsync());
            Assert.True(await worker.ProcessNextQueuedAsync(default));
            var completed = await worker.GetRunAsync(queued.Id, default);
            Assert.NotNull(completed);
            Assert.Equal("completed", completed.Status);
            Assert.True(completed.FullRescan);
            Assert.Single(await workerContext.LibrarySyncRuns.ToListAsync());
        });
    }

    [Fact]
    public async Task PriorDatabase_PreservesOldTrackWhenMigratedForward()
    {
        await WithDisposableDatabaseAsync(async connectionString =>
        {
            var trackId = Guid.NewGuid();
            await using (var priorContext = CreateContext(connectionString))
            {
                var migrator = priorContext.GetService<IMigrator>();
                await migrator.MigrateAsync(PriorMigration);
            }

            await using (var connection = new NpgsqlConnection(connectionString))
            {
                await connection.OpenAsync();
                await using var insert = new NpgsqlCommand("""
                    INSERT INTO "Tracks"
                        ("Id", "Title", "DurationSeconds", "FilePath", "BitRate", "Format", "CreatedAt", "UpdatedAt")
                    VALUES
                        (@id, 'legacy track', 123, 'tracks/legacy.mp3', 192, 'mp3', now(), now())
                    """, connection);
                insert.Parameters.AddWithValue("id", trackId);
                Assert.Equal(1, await insert.ExecuteNonQueryAsync());
            }

            await using (var currentContext = CreateContext(connectionString))
            {
                await currentContext.Database.MigrateAsync();
                var track = await currentContext.Tracks.AsNoTracking().SingleAsync(candidate => candidate.Id == trackId);

                Assert.Equal("legacy track", track.Title);
                Assert.Null(track.Codec);
                Assert.Null(track.ExactDurationMilliseconds);
                Assert.Null(track.FingerprintPayload);
                Assert.Null(track.FingerprintVersion);
            }
        });
    }

    [Fact]
    public async Task UpgradeBackfillsRevisionIdentityAndDeletingTrackKeepsIt()
    {
        await WithDisposableDatabaseAsync(async connectionString =>
        {
            var user = new User { Username = "member", Email = "member@example.test", PasswordHash = "hash" };
            var track = new Track { Title = "original", FilePath = "tracks/new.mp3" };
            var batch = new MusicImportBatch { ClientRequestId = "revision", RequestedByUserId = user.Id };
            var group = new MusicImportReviewGroup { BatchId = batch.Id, ExistingTrackId = track.Id };
            var revision = new TrackAudioRevision
            {
                TrackId = track.Id, ActingUserId = user.Id, ReviewGroupId = group.Id,
                PreviousObjectPath = "tracks/old.mp3", ReplacementObjectPath = track.FilePath
            };
            await using (var seed = CreateContext(connectionString))
            {
                await seed.Database.MigrateAsync();
                seed.AddRange(user, track, batch, group, revision);
                await seed.SaveChangesAsync();
                await seed.GetService<IMigrator>().MigrateAsync("20261218013041_AddTrackLyricsMetadata");
            }

            await using (var migrated = CreateContext(connectionString))
            {
                await migrated.Database.MigrateAsync();
                Assert.Equal(track.Id, (await migrated.TrackAudioRevisions.AsNoTracking().SingleAsync()).OriginalTrackId);
                Assert.Equal(1, await migrated.Tracks.Where(row => row.Id == track.Id).ExecuteDeleteAsync());
                var retained = await migrated.TrackAudioRevisions.AsNoTracking().SingleAsync();
                Assert.Null(retained.TrackId);
                Assert.Equal(track.Id, retained.OriginalTrackId);
                Assert.Equal("tracks/old.mp3", retained.PreviousObjectPath);
            }
        });
    }

    private static FollowDbContext CreateContext(string connectionString)
    {
        var options = new DbContextOptionsBuilder<FollowDbContext>()
            .UseNpgsql(connectionString)
            .Options;
        return new FollowDbContext(options);
    }

    private static async Task WithDisposableDatabaseAsync(Func<string, Task> test)
    {
        var adminConnectionString = Environment.GetEnvironmentVariable("FOLLOW_TEST_POSTGRES");
        if (string.IsNullOrWhiteSpace(adminConnectionString))
            throw new InvalidOperationException("FOLLOW_TEST_POSTGRES is required for real migration tests.");

        var databaseName = $"follow_ingestion_{Guid.NewGuid():N}";
        var adminBuilder = new NpgsqlConnectionStringBuilder(adminConnectionString);
        var databaseBuilder = new NpgsqlConnectionStringBuilder(adminConnectionString)
        {
            Database = databaseName,
            Pooling = false
        };

        await using var admin = new NpgsqlConnection(adminBuilder.ConnectionString);
        await admin.OpenAsync();
        await using (var create = new NpgsqlCommand($"CREATE DATABASE \"{databaseName}\"", admin))
            await create.ExecuteNonQueryAsync();

        try
        {
            await test(databaseBuilder.ConnectionString);
        }
        finally
        {
            await using var drop = new NpgsqlCommand($"DROP DATABASE \"{databaseName}\" WITH (FORCE)", admin);
            await drop.ExecuteNonQueryAsync();
        }
    }
}
