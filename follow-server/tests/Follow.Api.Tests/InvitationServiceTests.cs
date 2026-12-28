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

public class InvitationServiceTests
{
    [Fact]
    public async Task Issue_ReturnsRaw256BitTokenOnceAndStoresOnlyItsHashFor48Hours()
    {
        await using var context = CreateInMemoryContext();
        var admin = await SeedAdminAsync(context);
        var before = DateTime.UtcNow;

        var response = await new InvitationService(context).IssueAsync(
            admin.Id,
            new InvitationIssueRequest(" FAMILY@Example.com "));

        var secret = DecodeBase64Url(response.Token);
        Assert.Equal(32, secret.Length);
        var invitation = await context.UserInvitations.SingleAsync();
        Assert.Equal(SHA256.HashData(secret), invitation.TokenHash);
        Assert.DoesNotContain(response.Token, Convert.ToHexString(invitation.TokenHash));
        Assert.Equal("family@example.com", invitation.IntendedEmail);
        Assert.Equal(UserRole.Member, invitation.Role);
        Assert.InRange(invitation.ExpiresAt, before.AddHours(48), DateTime.UtcNow.AddHours(48).AddSeconds(2));

        var inspection = await new InvitationService(context).InspectAsync(response.Token);
        Assert.Equal(invitation.Id, inspection.Id);
        Assert.Equal(invitation.ExpiresAt, inspection.ExpiresAt);
        Assert.Equal("family@example.com", inspection.IntendedEmail);
        Assert.DoesNotContain(
            typeof(InvitationInspectionDto).GetProperties(),
            property => property.Name.Contains("Token", StringComparison.OrdinalIgnoreCase));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(169)]
    public async Task Issue_RejectsExpiryOutsideServerPolicy(int hours)
    {
        await using var context = CreateInMemoryContext();
        var admin = await SeedAdminAsync(context);

        var error = await Assert.ThrowsAsync<ApiContractException>(() =>
            new InvitationService(context).IssueAsync(
                admin.Id,
                new InvitationIssueRequest(null, "Member", hours)));

        Assert.Equal("invitation_expiry_invalid", error.ErrorCode);
    }

    [Fact]
    public async Task Issue_RejectsANonAdministrator()
    {
        await using var context = CreateInMemoryContext();
        var member = new User
        {
            Username = "member",
            Email = "member@example.com",
            PasswordHash = "hash",
            Role = UserRole.Member
        };
        context.Users.Add(member);
        await context.SaveChangesAsync();

        var error = await Assert.ThrowsAsync<ApiContractException>(() =>
            new InvitationService(context).IssueAsync(member.Id, new InvitationIssueRequest()));

        Assert.Equal("invitation_forbidden", error.ErrorCode);
        Assert.Equal(403, error.StatusCode);
    }

    [Theory]
    [InlineData("malformed", "invitation_invalid")]
    [InlineData("expired", "invitation_expired")]
    [InlineData("revoked", "invitation_revoked")]
    [InlineData("used", "invitation_used")]
    public async Task Inspect_RejectsUnavailableTokensWithStructuredCodes(string state, string expectedCode)
    {
        await using var context = CreateInMemoryContext();
        if (state == "malformed")
        {
            var malformed = await Assert.ThrowsAsync<ApiContractException>(() =>
                new InvitationService(context).InspectAsync("not a token"));
            Assert.Equal(expectedCode, malformed.ErrorCode);
            return;
        }

        var admin = await SeedAdminAsync(context);
        var response = await new InvitationService(context).IssueAsync(admin.Id, new InvitationIssueRequest());
        var invitation = await context.UserInvitations.SingleAsync();
        if (state == "expired") invitation.ExpiresAt = DateTime.UtcNow.AddMinutes(-1);
        if (state == "revoked") invitation.RevokedAt = DateTime.UtcNow;
        if (state == "used") invitation.UsedAt = DateTime.UtcNow;
        await context.SaveChangesAsync();

        var error = await Assert.ThrowsAsync<ApiContractException>(() =>
            new InvitationService(context).InspectAsync(response.Token));

        Assert.Equal(expectedCode, error.ErrorCode);
    }

    [Theory]
    [InlineData("malformed", "invitation_invalid")]
    [InlineData("expired", "invitation_expired")]
    [InlineData("revoked", "invitation_revoked")]
    [InlineData("used", "invitation_used")]
    public async Task Accept_UnavailableTokenNeverCreatesAUserOrSession(
        string state,
        string expectedCode)
    {
        await using var context = CreateInMemoryContext();
        var admin = await SeedAdminAsync(context);
        var invitations = new InvitationService(context);
        var issued = await invitations.IssueAsync(admin.Id, new InvitationIssueRequest());
        var invitation = await context.UserInvitations.SingleAsync();
        if (state == "expired") invitation.ExpiresAt = DateTime.UtcNow.AddMinutes(-1);
        if (state == "revoked") invitation.RevokedAt = DateTime.UtcNow;
        if (state == "used") invitation.UsedAt = DateTime.UtcNow;
        await context.SaveChangesAsync();
        var token = state == "malformed" ? "not-a-token" : issued.Token;

        var error = await Assert.ThrowsAsync<ApiContractException>(() =>
            CreateAuthService(context, invitations).AcceptInvitationAsync(
                new InvitationAcceptRequest(
                    token,
                    "new.member",
                    "new.member@example.com",
                    "StrongPassword!2026")));

        Assert.Equal(expectedCode, error.ErrorCode);
        Assert.Equal(1, await context.Users.CountAsync());
        Assert.Empty(context.UserSessions);
    }

    [Fact]
    public async Task Accept_CreatesNormalizedMemberAndBodySessionAtomically()
    {
        await using var context = CreateInMemoryContext();
        var admin = await SeedAdminAsync(context);
        var invitations = new InvitationService(context);
        var issued = await invitations.IssueAsync(
            admin.Id,
            new InvitationIssueRequest("member@example.com"));
        var auth = CreateAuthService(context, invitations);

        var response = await auth.AcceptInvitationAsync(
            new InvitationAcceptRequest(
                issued.Token,
                "  Ｍember.User  ",
                " MEMBER@Example.com ",
                "StrongPassword!2026",
                "Family iPhone"),
            "test-agent");

        Assert.Equal("member.user", response.User.Username);
        Assert.Equal("member@example.com", response.User.Email);
        Assert.Equal(nameof(UserRole.Member), response.User.Role);
        Assert.NotNull(response.AccessToken);
        Assert.NotNull(response.RefreshToken);
        var session = await context.UserSessions.SingleAsync();
        Assert.Equal("body", session.ClientType);
        Assert.Equal("Family iPhone", session.DeviceName);
        Assert.Equal("test-agent", session.UserAgent);
        Assert.Equal(32, session.RefreshTokenHash.Length);
        Assert.NotNull((await context.UserInvitations.SingleAsync()).UsedAt);
    }

    [Fact]
    public async Task Accept_LeavesInvitationUnusedWhenIdentityConflicts()
    {
        await using var context = CreateInMemoryContext();
        var admin = await SeedAdminAsync(context);
        context.Users.Add(new User
        {
            Username = "existing",
            Email = "existing@example.com",
            PasswordHash = "hash",
            Role = UserRole.Member
        });
        await context.SaveChangesAsync();
        var invitations = new InvitationService(context);
        var issued = await invitations.IssueAsync(admin.Id, new InvitationIssueRequest());

        var error = await Assert.ThrowsAsync<ApiContractException>(() =>
            CreateAuthService(context, invitations).AcceptInvitationAsync(
                new InvitationAcceptRequest(
                    issued.Token,
                    "existing",
                    "different@example.com",
                    "StrongPassword!2026")));

        Assert.Equal("identity_conflict", error.ErrorCode);
        Assert.Null((await context.UserInvitations.SingleAsync()).UsedAt);
    }

    [Theory]
    [InlineData("x", "member@example.com", "StrongPassword!2026")]
    [InlineData("member", "not-an-email", "StrongPassword!2026")]
    [InlineData("member", "member@example.com", "weak")]
    public async Task Accept_RejectsInvalidAccountDetailsWithStableCode(
        string username,
        string email,
        string password)
    {
        await using var context = CreateInMemoryContext();
        var admin = await SeedAdminAsync(context);
        var invitations = new InvitationService(context);
        var issued = await invitations.IssueAsync(admin.Id, new InvitationIssueRequest());

        var error = await Assert.ThrowsAsync<ApiContractException>(() =>
            CreateAuthService(context, invitations).AcceptInvitationAsync(
                new InvitationAcceptRequest(issued.Token, username, email, password)));

        Assert.Equal("account_details_invalid", error.ErrorCode);
        Assert.Null((await context.UserInvitations.SingleAsync()).UsedAt);
    }

    [Fact]
    public async Task PostgreSqlConcurrentAcceptance_HasExactlyOneWinnerAndOneCreatedSession()
    {
        await WithDisposableDatabaseAsync(async connectionString =>
        {
            await using (var seedContext = CreatePostgresContext(connectionString))
            {
                await seedContext.Database.MigrateAsync();
                var admin = await SeedAdminAsync(seedContext);
                var issued = await new InvitationService(seedContext).IssueAsync(
                    admin.Id,
                    new InvitationIssueRequest());

                await using var firstContext = CreatePostgresContext(connectionString);
                await using var secondContext = CreatePostgresContext(connectionString);
                var outcomes = await Task.WhenAll(
                    CaptureAcceptanceAsync(firstContext, issued.Token, "first", "first@example.com"),
                    CaptureAcceptanceAsync(secondContext, issued.Token, "second", "second@example.com"));

                Assert.Single(outcomes.OfType<AuthResponse>());
                var rejected = Assert.Single(outcomes.OfType<ApiContractException>());
                Assert.Equal("invitation_used", rejected.ErrorCode);
            }

            await using var verification = CreatePostgresContext(connectionString);
            Assert.Equal(2, await verification.Users.CountAsync());
            Assert.Equal(1, await verification.UserSessions.CountAsync());
            Assert.NotNull((await verification.UserInvitations.SingleAsync()).UsedAt);
        });
    }

    private static async Task<object> CaptureAcceptanceAsync(
        FollowDbContext context,
        string token,
        string username,
        string email)
    {
        try
        {
            var invitations = new InvitationService(context);
            return await CreateAuthService(context, invitations).AcceptInvitationAsync(
                new InvitationAcceptRequest(
                    token,
                    username,
                    email,
                    "StrongPassword!2026"));
        }
        catch (Exception exception)
        {
            return exception;
        }
    }

    private static AuthService CreateAuthService(
        FollowDbContext context,
        IInvitationService invitations)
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
            invitations);
    }

    private static FollowDbContext CreateInMemoryContext() => new(
        new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options);

    private static FollowDbContext CreatePostgresContext(string connectionString) => new(
        new DbContextOptionsBuilder<FollowDbContext>()
            .UseNpgsql(connectionString)
            .Options);

    private static async Task<User> SeedAdminAsync(FollowDbContext context)
    {
        var admin = new User
        {
            Username = "admin",
            Email = "admin@example.com",
            PasswordHash = "hash",
            Role = UserRole.Admin
        };
        context.Users.Add(admin);
        await context.SaveChangesAsync();
        return admin;
    }

    private static byte[] DecodeBase64Url(string value)
    {
        var encoded = value.Replace('-', '+').Replace('_', '/');
        encoded = encoded.PadRight(encoded.Length + ((4 - encoded.Length % 4) % 4), '=');
        return Convert.FromBase64String(encoded);
    }

    private static async Task WithDisposableDatabaseAsync(Func<string, Task> test)
    {
        var adminConnectionString = Environment.GetEnvironmentVariable("FOLLOW_TEST_POSTGRES");
        if (string.IsNullOrWhiteSpace(adminConnectionString))
            throw new InvalidOperationException("FOLLOW_TEST_POSTGRES is required for invitation concurrency tests.");

        var databaseName = $"follow_invitation_{Guid.NewGuid():N}";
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
        public string GenerateAccessToken(User user, Guid sessionId) =>
            $"access:{user.Email}:{sessionId}";
    }
}
