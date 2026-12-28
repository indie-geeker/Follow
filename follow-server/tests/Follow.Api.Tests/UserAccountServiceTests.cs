using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Follow.Shared.Errors;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;

namespace Follow.Api.Tests;

public class UserAccountServiceTests
{
    [Fact]
    public async Task InvitationAcceptance_CreatesNormalizedMember()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);
        var token = await IssueInvitationAsync(context, "Member");

        var response = await service.AcceptInvitationAsync(new InvitationAcceptRequest(
            token,
            "  Ｍember.User  ",
            "  MEMBER@Example.com ",
            "StrongPassword!2026"));

        Assert.Equal("member.user", response.User.Username);
        Assert.Equal("member@example.com", response.User.Email);
        Assert.Equal(nameof(UserRole.Member), response.User.Role);
        var created = await context.Users.SingleAsync(u => u.Email == "member@example.com");
        Assert.Equal(UserRole.Member, created.Role);
    }

    [Fact]
    public async Task InvitationAcceptance_AcceptsPasswordWithoutCharacterMix()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);
        var token = await IssueInvitationAsync(context, "Member");

        var response = await service.AcceptInvitationAsync(
            new InvitationAcceptRequest(token, "member", "member@example.com", "password"));

        Assert.Equal("member", response.User.Username);
        var created = await context.Users.SingleAsync(u => u.Email == "member@example.com");
        Assert.Equal("hashed:password", created.PasswordHash);
    }

    [Fact]
    public async Task InvitationAcceptance_RejectsTooShortPassword()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);
        var token = await IssueInvitationAsync(context, "Member");

        var error = await Assert.ThrowsAsync<ApiContractException>(() => service.AcceptInvitationAsync(
            new InvitationAcceptRequest(token, "member", "member@example.com", "short")));
        Assert.Equal("account_details_invalid", error.ErrorCode);
    }

    [Fact]
    public async Task InvitationAcceptance_CreatesRequestedAdminRoleWithNormalizedCredentials()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);
        var token = await IssueInvitationAsync(context, "Admin");

        var response = await service.AcceptInvitationAsync(new InvitationAcceptRequest(
            token,
            "  Invited.User ",
            " INVITED@Example.com ",
            "StrongPassword!2026"));

        Assert.Equal("invited.user", response.User.Username);
        Assert.Equal("invited@example.com", response.User.Email);
        Assert.Equal(nameof(UserRole.Admin), response.User.Role);
    }

    [Fact]
    public async Task InvitationAcceptance_RejectsCanonicalDuplicate()
    {
        await using var context = CreateContext();
        var service = CreateAuthService(context);
        var firstToken = await IssueInvitationAsync(context, "Member");
        var secondToken = await IssueInvitationAsync(context, "Member");

        await service.AcceptInvitationAsync(new InvitationAcceptRequest(
            firstToken,
            "member.user",
            "member@example.com",
            "StrongPassword!2026"));

        var error = await Assert.ThrowsAsync<ApiContractException>(() => service.AcceptInvitationAsync(
            new InvitationAcceptRequest(
                secondToken,
                " MEMBER.USER ",
                "another@example.com",
                "AnotherStrong!2026")));
        Assert.Equal("identity_conflict", error.ErrorCode);
    }

    [Fact]
    public async Task InvitationIssue_RejectsNumericRoleValues()
    {
        await using var context = CreateContext();
        var admin = new User
        {
            Username = "seedadmin",
            Email = "seedadmin@example.com",
            PasswordHash = "hash",
            Role = UserRole.Admin
        };
        context.Users.Add(admin);
        await context.SaveChangesAsync();
        var invitations = new InvitationService(context);

        var error = await Assert.ThrowsAsync<ApiContractException>(() => invitations.IssueAsync(
            admin.Id,
            new InvitationIssueRequest(Role: "0")));
        Assert.Equal("invitation_role_invalid", error.ErrorCode);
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
        var service = new AdminService(context);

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
        var service = new AdminService(context);

        await service.UpdateUserRoleAsync(user.Id, UserRole.Admin);

        var session = await context.UserSessions.SingleAsync();
        Assert.NotNull(session.RevokedAt);
        Assert.Equal("role-changed", session.RevokedReason);
        Assert.Equal(1, session.Version);
    }

    [Fact]
    public async Task DeleteUser_NullifiesImportBatchAndAudioRevisionAuditReferences()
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

        var service = new AdminService(context);

        Assert.True(await service.DeleteUserAsync(userWithBatch.Id));
        Assert.True(await service.DeleteUserAsync(userWithRevision.Id));

        Assert.Empty(await context.Users.ToListAsync());
        Assert.Null((await context.MusicImportBatches.SingleAsync()).RequestedByUserId);
        Assert.Null((await context.TrackAudioRevisions.SingleAsync()).ActingUserId);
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
        var token = await IssueInvitationAsync(context, "Member");
        var accepted = await service.AcceptInvitationAsync(
            new InvitationAcceptRequest(token, "ipuser", "ipuser@example.com", "StrongPassword!2026"),
            "TestAgent/1.0",
            "203.0.113.42");

        var sessions = await service.GetSessionsAsync(accepted.User.Id, accepted.SessionId);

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
        var service = new AdminService(context, config);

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

    private static async Task<string> IssueInvitationAsync(FollowDbContext context, string role)
    {
        var admin = await context.Users.FirstOrDefaultAsync(user => user.Role == UserRole.Admin);
        if (admin == null)
        {
            admin = new User
            {
                Username = "seed.admin",
                Email = "seed.admin@example.com",
                PasswordHash = "hash",
                Role = UserRole.Admin
            };
            context.Users.Add(admin);
            await context.SaveChangesAsync();
        }

        var issued = await new InvitationService(context)
            .IssueAsync(admin.Id, new InvitationIssueRequest(Role: role));
        return issued.Token;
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
