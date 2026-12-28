using System.Security.Cryptography;
using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Follow.Shared.Errors;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Npgsql;

namespace Follow.Api.Tests;

public class UserAccountDeletionTests
{
    [Fact]
    public void Model_PreservesHistoricalAuditRowsWithNullableActors()
    {
        using var context = CreateInMemoryContext();
        var batch = context.Model.FindEntityType(typeof(MusicImportBatch))!;
        var revision = context.Model.FindEntityType(typeof(TrackAudioRevision))!;

        Assert.True(batch.FindProperty(nameof(MusicImportBatch.RequestedByUserId))!.IsNullable);
        Assert.Equal(
            DeleteBehavior.SetNull,
            batch.GetForeignKeys().Single(key => key.PrincipalEntityType.ClrType == typeof(User)).DeleteBehavior);
        Assert.True(revision.FindProperty(nameof(TrackAudioRevision.ActingUserId))!.IsNullable);
        Assert.Equal(
            DeleteBehavior.SetNull,
            revision.GetForeignKeys().Single(key => key.PrincipalEntityType.ClrType == typeof(User)).DeleteBehavior);
    }

    [Fact]
    public async Task DeleteAccount_RequiresTheActiveSessionAndCurrentPassword()
    {
        await using var context = CreateInMemoryContext();
        var (member, session) = await SeedUserWithSessionAsync(context, "member", UserRole.Member, 1);
        var service = CreateAuthService(context);

        var wrongPassword = await Assert.ThrowsAsync<ApiContractException>(() =>
            service.DeleteAccountAsync(
                member.Id,
                session.Id,
                new DeleteAccountRequest("WrongPassword!2026")));
        Assert.Equal("current_password_invalid", wrongPassword.ErrorCode);
        Assert.True(await context.Users.AnyAsync(user => user.Id == member.Id));

        session.RevokedAt = DateTime.UtcNow;
        await context.SaveChangesAsync();
        var inactive = await Assert.ThrowsAsync<ApiContractException>(() =>
            service.DeleteAccountAsync(
                member.Id,
                session.Id,
                new DeleteAccountRequest("StrongPassword!2026")));
        Assert.Equal("account_unauthorized", inactive.ErrorCode);
        Assert.True(await context.Users.AnyAsync(user => user.Id == member.Id));
    }

    [Fact]
    public async Task DeleteAccount_RejectsTheFinalAdministratorWithAStableCode()
    {
        await using var context = CreateInMemoryContext();
        var (administrator, session) = await SeedUserWithSessionAsync(
            context,
            "admin",
            UserRole.Admin,
            1);

        var error = await Assert.ThrowsAsync<ApiContractException>(() =>
            CreateAuthService(context).DeleteAccountAsync(
                administrator.Id,
                session.Id,
                new DeleteAccountRequest("StrongPassword!2026")));

        Assert.Equal(409, error.StatusCode);
        Assert.Equal("last_admin", error.ErrorCode);
        Assert.True(await context.Users.AnyAsync(user => user.Id == administrator.Id));
    }

    [Fact]
    public async Task PostgreSqlDeletion_RemovesOnlyPersonalDataAndNullsHistoricalActors()
    {
        await WithDisposableDatabaseAsync(async connectionString =>
        {
            Guid memberId;
            Guid otherUserId;
            Guid sessionId;
            Guid trackId;
            Guid albumId;
            Guid artistId;
            Guid tagId;
            Guid batchId;
            Guid revisionId;

            await using (var context = CreatePostgresContext(connectionString))
            {
                await context.Database.MigrateAsync();
                var (member, session) = await SeedUserWithSessionAsync(
                    context,
                    "member",
                    UserRole.Member,
                    1);
                var (other, _) = await SeedUserWithSessionAsync(
                    context,
                    "other",
                    UserRole.Member,
                    3);
                var secondMemberSession = NewSession(member, 2);
                member.Sessions.Add(secondMemberSession);

                var artist = new Artist { Name = "Family Artist" };
                var album = new Album { Title = "Family Album", Artist = artist };
                var track = new Track
                {
                    Title = "Family Track",
                    DurationSeconds = 120,
                    FilePath = "tracks/family.mp3",
                    Artist = artist,
                    Album = album
                };
                var tag = new Tag { Name = "Family" };
                var trackTag = new TrackTag { Track = track, Tag = tag };
                var memberFavorite = new Favorite { User = member, Track = track };
                var memberHistory = new PlayHistory { User = member, Track = track };
                track.TrackTags.Add(trackTag);
                member.Favorites.Add(memberFavorite);
                member.PlayHistories.Add(memberHistory);
                var playlist = new Playlist { Name = "Personal", User = member };
                var playlistTrack = new PlaylistTrack { Playlist = playlist, Track = track };
                playlist.PlaylistTracks.Add(playlistTrack);
                member.Playlists.Add(playlist);
                var otherFavorite = new Favorite { User = other, Track = track };
                other.Favorites.Add(otherFavorite);

                var batch = new MusicImportBatch
                {
                    RequestedByUser = member,
                    RequestedByUserId = member.Id,
                    ClientRequestId = "account-deletion-audit",
                    RelativeDirectory = "family"
                };
                var review = new MusicImportReviewGroup { Batch = batch };
                var revision = new TrackAudioRevision
                {
                    Track = track,
                    ReviewGroup = review,
                    ActingUser = member,
                    ActingUserId = member.Id,
                    PreviousObjectPath = "tracks/old.mp3",
                    ReplacementObjectPath = "tracks/family.mp3"
                };
                review.AudioRevisions.Add(revision);
                context.AddRange(
                    secondMemberSession,
                    artist,
                    album,
                    track,
                    tag,
                    trackTag,
                    memberFavorite,
                    memberHistory,
                    playlist,
                    playlistTrack,
                    otherFavorite,
                    batch,
                    review,
                    revision);
                await context.SaveChangesAsync();

                memberId = member.Id;
                otherUserId = other.Id;
                sessionId = session.Id;
                trackId = track.Id;
                albumId = album.Id;
                artistId = artist.Id;
                tagId = tag.Id;
                batchId = batch.Id;
                revisionId = revision.Id;
            }

            await using (var deletionContext = CreatePostgresContext(connectionString))
            {
                await CreateAuthService(deletionContext).DeleteAccountAsync(
                    memberId,
                    sessionId,
                    new DeleteAccountRequest("StrongPassword!2026"));
            }

            await using var verification = CreatePostgresContext(connectionString);
            Assert.False(await verification.Users.AnyAsync(user => user.Id == memberId));
            Assert.True(await verification.Users.AnyAsync(user => user.Id == otherUserId));
            Assert.Empty(await verification.UserSessions.Where(item => item.UserId == memberId).ToListAsync());
            Assert.Empty(await verification.Favorites.Where(item => item.UserId == memberId).ToListAsync());
            Assert.Empty(await verification.PlayHistories.Where(item => item.UserId == memberId).ToListAsync());
            Assert.Empty(await verification.Playlists.Where(item => item.UserId == memberId).ToListAsync());
            Assert.Single(await verification.Favorites.Where(item => item.UserId == otherUserId).ToListAsync());
            Assert.True(await verification.Tracks.AnyAsync(item => item.Id == trackId));
            Assert.True(await verification.Albums.AnyAsync(item => item.Id == albumId));
            Assert.True(await verification.Artists.AnyAsync(item => item.Id == artistId));
            Assert.True(await verification.Tags.AnyAsync(item => item.Id == tagId));
            Assert.Null((await verification.MusicImportBatches.SingleAsync(item => item.Id == batchId)).RequestedByUserId);
            Assert.Null((await verification.TrackAudioRevisions.SingleAsync(item => item.Id == revisionId)).ActingUserId);

            await using var repeatedContext = CreatePostgresContext(connectionString);
            var repeated = await Assert.ThrowsAsync<ApiContractException>(() =>
                CreateAuthService(repeatedContext).DeleteAccountAsync(
                    memberId,
                    sessionId,
                    new DeleteAccountRequest("StrongPassword!2026")));
            Assert.Equal("account_unauthorized", repeated.ErrorCode);
        });
    }

    [Fact]
    public async Task PostgreSqlConcurrentDeletionAndDemotion_AlwaysLeavesAnAdministrator()
    {
        await WithDisposableDatabaseAsync(async connectionString =>
        {
            Guid firstAdminId;
            Guid firstSessionId;
            Guid secondAdminId;
            await using (var seed = CreatePostgresContext(connectionString))
            {
                await seed.Database.MigrateAsync();
                var (first, firstSession) = await SeedUserWithSessionAsync(
                    seed,
                    "first.admin",
                    UserRole.Admin,
                    1);
                var (second, _) = await SeedUserWithSessionAsync(
                    seed,
                    "second.admin",
                    UserRole.Admin,
                    2);
                firstAdminId = first.Id;
                firstSessionId = firstSession.Id;
                secondAdminId = second.Id;
            }

            await using var deletionContext = CreatePostgresContext(connectionString);
            await using var demotionContext = CreatePostgresContext(connectionString);
            var outcomes = await Task.WhenAll(
                CaptureDeletionAsync(deletionContext, firstAdminId, firstSessionId),
                CaptureDemotionAsync(demotionContext, secondAdminId));

            Assert.Single(outcomes, outcome => outcome is string);
            Assert.Single(outcomes, outcome => outcome is Exception);

            await using var verification = CreatePostgresContext(connectionString);
            Assert.Equal(1, await verification.Users.CountAsync(user => user.Role == UserRole.Admin));
        });
    }

    private static async Task<object> CaptureDeletionAsync(
        FollowDbContext context,
        Guid userId,
        Guid sessionId)
    {
        try
        {
            await CreateAuthService(context).DeleteAccountAsync(
                userId,
                sessionId,
                new DeleteAccountRequest("StrongPassword!2026"));
            return "deleted";
        }
        catch (Exception exception)
        {
            return exception;
        }
    }

    private static async Task<object> CaptureDemotionAsync(FollowDbContext context, Guid userId)
    {
        try
        {
            _ = await new AdminService(context).UpdateUserRoleAsync(userId, UserRole.Member);
            return "demoted";
        }
        catch (Exception exception)
        {
            return exception;
        }
    }

    private static AuthService CreateAuthService(FollowDbContext context)
    {
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["JwtSettings:RefreshTokenExpirationDays"] = "7",
                ["JwtSettings:SecretKey"] = "test-only-signing-key-32-bytes-long"
            })
            .Build();
        return new AuthService(
            context,
            new TestPasswordHasher(),
            new TestJwtService(),
            new RefreshTokenProtector(configuration),
            configuration,
            new InvitationService(context));
    }

    private static async Task<(User User, UserSession Session)> SeedUserWithSessionAsync(
        FollowDbContext context,
        string username,
        UserRole role,
        byte hashSeed)
    {
        var user = new User
        {
            Username = username,
            Email = $"{username}@example.com",
            PasswordHash = "hashed:StrongPassword!2026",
            Role = role
        };
        var session = NewSession(user, hashSeed);
        user.Sessions.Add(session);
        context.Users.Add(user);
        await context.SaveChangesAsync();
        return (user, session);
    }

    private static UserSession NewSession(User user, byte hashSeed)
    {
        var hash = SHA256.HashData([hashSeed]);
        return new UserSession
        {
            User = user,
            UserId = user.Id,
            RefreshTokenHash = hash,
            ClientType = "body",
            ExpiresAt = DateTime.UtcNow.AddDays(7)
        };
    }

    private static FollowDbContext CreateInMemoryContext() => new(
        new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options);

    private static FollowDbContext CreatePostgresContext(string connectionString) => new(
        new DbContextOptionsBuilder<FollowDbContext>()
            .UseNpgsql(connectionString)
            .Options);

    private static async Task WithDisposableDatabaseAsync(Func<string, Task> test)
    {
        var adminConnectionString = Environment.GetEnvironmentVariable("FOLLOW_TEST_POSTGRES");
        if (string.IsNullOrWhiteSpace(adminConnectionString))
            throw new InvalidOperationException("FOLLOW_TEST_POSTGRES is required for account deletion tests.");

        var databaseName = $"follow_account_deletion_{Guid.NewGuid():N}";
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

    private sealed class TestPasswordHasher : IPasswordHasher
    {
        public string HashPassword(string password) => $"hashed:{password}";
        public bool VerifyPassword(string password, string hashedPassword) =>
            hashedPassword == $"hashed:{password}";
    }

    private sealed class TestJwtService : IJwtService
    {
        public string GenerateAccessToken(User user, Guid sessionId) => "unused";
    }
}
