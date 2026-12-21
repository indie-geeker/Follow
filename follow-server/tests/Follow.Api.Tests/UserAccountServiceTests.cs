using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;

namespace Follow.Api.Tests;

public class UserAccountServiceTests
{
    [Fact]
    public async Task PublicRegistration_AlwaysCreatesNormalizedMember()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);

        var response = await service.RegisterAsync(new RegisterRequest(
            "  Ｍember.User  ",
            "  MEMBER@Example.com ",
            "StrongPassword!2026"));

        Assert.Equal("member.user", response.User.Username);
        Assert.Equal("member@example.com", response.User.Email);
        Assert.Equal(nameof(UserRole.Member), response.User.Role);
        Assert.Equal(nameof(UserRole.Member), (await context.Users.SingleAsync()).Role.ToString());
    }

    [Fact]
    public async Task PublicRegistration_AcceptsPasswordWithoutCharacterMix()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);

        var response = await service.RegisterAsync(
            new RegisterRequest("member", "member@example.com", "password"));

        Assert.Equal("member", response.User.Username);
        Assert.Equal("hashed:password", (await context.Users.SingleAsync()).PasswordHash);
    }

    [Fact]
    public async Task PublicRegistration_RejectsTooShortPassword()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);

        await Assert.ThrowsAnyAsync<ArgumentException>(() => service.RegisterAsync(
            new RegisterRequest("member", "member@example.com", "short")));
    }

    [Fact]
    public async Task AdminCreateUser_CreatesRequestedRoleWithNormalizedCredentials()
    {
        await using var context = CreateContext();
        var service = new AdminService(context, new TestPasswordHasher());

        var user = await service.CreateUserAsync(new CreateUserRequest(
            "  Invited.User ",
            " INVITED@Example.com ",
            "StrongPassword!2026",
            "Admin"));

        Assert.Equal("invited.user", user.Username);
        Assert.Equal("invited@example.com", user.Email);
        Assert.Equal(nameof(UserRole.Admin), user.Role);
    }

    [Fact]
    public async Task AdminCreateUser_RejectsCanonicalDuplicate()
    {
        await using var context = CreateContext();
        var service = new AdminService(context, new TestPasswordHasher());

        await service.CreateUserAsync(new CreateUserRequest(
            "member.user",
            "member@example.com",
            "StrongPassword!2026",
            "Member"));

        await Assert.ThrowsAnyAsync<InvalidOperationException>(() => service.CreateUserAsync(
            new CreateUserRequest(
                " MEMBER.USER ",
                "another@example.com",
                "AnotherStrong!2026",
                "Member")));
    }

    [Fact]
    public async Task AdminCreateUser_RejectsNumericRoleValues()
    {
        await using var context = CreateContext();
        var service = new AdminService(context, new TestPasswordHasher());

        await Assert.ThrowsAnyAsync<ArgumentException>(() => service.CreateUserAsync(
            new CreateUserRequest(
                "member",
                "member@example.com",
                "StrongPassword!2026",
                "0")));
    }

    [Fact]
    public async Task UpdateRole_CannotDemoteLastAdministrator()
    {
        await using var context = CreateContext();
        var admin = new User
        {
            Username = "admin",
            Email = "admin@example.com",
            PasswordHash = "hash",
            Role = UserRole.Admin
        };
        context.Users.Add(admin);
        await context.SaveChangesAsync();
        var service = new AdminService(context, new TestPasswordHasher());

        await Assert.ThrowsAnyAsync<InvalidOperationException>(() =>
            service.UpdateUserRoleAsync(admin.Id, UserRole.Member));

        Assert.Equal(UserRole.Admin, (await context.Users.SingleAsync()).Role);
    }

    [Fact]
    public async Task UpdateRole_RevokesExistingSessionsInSameSave()
    {
        await using var context = CreateContext();
        var user = new User
        {
            Username = "member",
            Email = "member@example.com",
            PasswordHash = "hash",
            Role = UserRole.Member
        };
        user.Sessions.Add(new UserSession
        {
            User = user,
            UserId = user.Id,
            RefreshTokenHash = new byte[32],
            ClientType = "body",
            ExpiresAt = DateTime.UtcNow.AddDays(7)
        });
        context.Users.Add(user);
        await context.SaveChangesAsync();
        var service = new AdminService(context, new TestPasswordHasher());

        await service.UpdateUserRoleAsync(user.Id, UserRole.Admin);

        var session = await context.UserSessions.SingleAsync();
        Assert.NotNull(session.RevokedAt);
        Assert.Equal("role-changed", session.RevokedReason);
        Assert.Equal(1, session.Version);
    }

    [Fact]
    public async Task DeleteUser_RejectsUserReferencedByImportBatchesOrAudioRevisions()
    {
        await using var context = CreateContext();
        var userWithBatch = new User
        {
            Username = "importer",
            Email = "importer@example.com",
            PasswordHash = "hash",
            Role = UserRole.Member
        };
        var userWithRevision = new User
        {
            Username = "reviewer",
            Email = "reviewer@example.com",
            PasswordHash = "hash",
            Role = UserRole.Member
        };
        var track = new Track
        {
            Title = "Revised Track",
            FilePath = "tracks/revised/audio.flac"
        };
        var batch = new MusicImportBatch
        {
            RequestedByUser = userWithBatch,
            RequestedByUserId = userWithBatch.Id,
            ClientRequestId = "user-delete-guard"
        };
        var group = new MusicImportReviewGroup
        {
            Batch = batch,
            BatchId = batch.Id
        };
        var revision = new TrackAudioRevision
        {
            Track = track,
            TrackId = track.Id,
            ReviewGroup = group,
            ReviewGroupId = group.Id,
            ActingUser = userWithRevision,
            ActingUserId = userWithRevision.Id,
            PreviousObjectPath = "tracks/revised/old.mp3",
            ReplacementObjectPath = "tracks/revised/audio.flac"
        };
        context.AddRange(userWithBatch, userWithRevision, track, batch, group, revision);
        await context.SaveChangesAsync();

        var service = new AdminService(context, new TestPasswordHasher());

        await Assert.ThrowsAnyAsync<InvalidOperationException>(() =>
            service.DeleteUserAsync(userWithBatch.Id));
        await Assert.ThrowsAnyAsync<InvalidOperationException>(() =>
            service.DeleteUserAsync(userWithRevision.Id));

        Assert.Equal(2, await context.Users.CountAsync());
    }

    [Theory]
    [InlineData("0")]
    [InlineData("99")]
    public void RoleParser_RejectsNumericValues(string value)
    {
        Assert.False(Follow.Api.Endpoints.AdminEndpoints.TryParseRole(value, out _));
    }

    [Fact]
    public async Task Login_RecordsClientIpAddressAndExposesItInSessions()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);
        await service.RegisterAsync(
            new RegisterRequest("ipuser", "ipuser@example.com", "StrongPassword!2026"),
            "TestAgent/1.0",
            "203.0.113.42");

        var user = await context.Users.SingleAsync();
        var session = await context.UserSessions.SingleAsync();
        var sessions = await service.GetSessionsAsync(user.Id, session.Id);

        var dto = Assert.Single(sessions);
        Assert.Equal("203.0.113.42", dto.IpAddress);
    }

    [Fact]
    public async Task AdminService_ProtectsEnvironmentBootstrapAdminFromDemoteAndDelete()
    {
        await using var context = CreateContext();
        var envAdmin = new User
        {
            Username = "rootadmin",
            Email = "root@example.com",
            PasswordHash = "hash",
            Role = UserRole.Admin
        };
        var secondAdmin = new User
        {
            Username = "otheradmin",
            Email = "other@example.com",
            PasswordHash = "hash",
            Role = UserRole.Admin
        };
        context.Users.AddRange(envAdmin, secondAdmin);
        await context.SaveChangesAsync();

        var config = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["AdminAccount:Username"] = "rootadmin",
                ["AdminAccount:Email"] = "root@example.com"
            })
            .Build();
        var service = new AdminService(context, new TestPasswordHasher(), config);

        await Assert.ThrowsAnyAsync<InvalidOperationException>(() =>
            service.UpdateUserRoleAsync(envAdmin.Id, UserRole.Member));
        await Assert.ThrowsAnyAsync<InvalidOperationException>(() =>
            service.DeleteUserAsync(envAdmin.Id));

        // Second non-env admin CAN still be demoted
        var demoted = await service.UpdateUserRoleAsync(secondAdmin.Id, UserRole.Member);
        Assert.Equal("Member", demoted?.Role);
    }

    private static FollowDbContext CreateContext()
    {
        var options = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options;

        return new FollowDbContext(options);
    }

    private static AuthService CreateAuthService(FollowDbContext context)
    {
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["JwtSettings:RefreshTokenExpirationDays"] = "7"
            })
            .Build();

        return new AuthService(
            context,
            new TestPasswordHasher(),
            new TestJwtService(),
            new RefreshTokenProtector(),
            configuration);
    }

    private sealed class TestPasswordHasher : IPasswordHasher
    {
        public string HashPassword(string password) => $"hashed:{password}";

        public bool VerifyPassword(string password, string hashedPassword) =>
            hashedPassword == $"hashed:{password}";
    }

    private sealed class TestJwtService : IJwtService
    {
        public string GenerateAccessToken(User user, Guid sessionId) =>
            $"access:{user.Email}:{sessionId}";
    }
}
