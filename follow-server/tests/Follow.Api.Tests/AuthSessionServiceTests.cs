using System.Net;
using System.Net.Http.Json;
using Follow.Api.Auth;
using Follow.Api.Endpoints;
using Follow.Api.RateLimiting;
using Follow.Infrastructure.Options;
using Follow.Core.Exceptions;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.DependencyInjection;
using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Microsoft.EntityFrameworkCore.Storage;
using Microsoft.Extensions.Configuration;

namespace Follow.Api.Tests;

public class AuthSessionServiceTests
{
    [Fact]
    public async Task AcceptInvitation_StoresOnlyRefreshTokenHash()
    {
        await using var context = CreateContext();
        var service = CreateService(context);

        var response = await RegisterViaInvitationAsync(
            context,
            service,
            "member",
            "member@example.com",
            "StrongPassword!2026",
            "Family iPhone");

        var session = await context.UserSessions.SingleAsync();
        Assert.Equal(response.SessionId, session.Id);
        Assert.NotNull(response.RefreshToken);
        Assert.DoesNotContain(response.RefreshToken!, Convert.ToHexString(session.RefreshTokenHash));
        Assert.Equal("Family iPhone", session.DeviceName);
        Assert.Equal("body", session.ClientType);
    }

    [Fact]
    public async Task Login_TruncatesOversizedUserAgentWhileRejectingOversizedDeviceName()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        var longUserAgent = "  " + new string('A', 256) + new string('B', 44) + "  ";

        var registered = await RegisterViaInvitationAsync(
            context,
            service,
            "member",
            "member@example.com",
            "StrongPassword!2026",
            "Web",
            longUserAgent);

        var session = await context.UserSessions.SingleAsync(item => item.Id == registered.SessionId);
        Assert.Equal(256, session.UserAgent!.Length);
        Assert.Equal(new string('A', 256), session.UserAgent);

        await Assert.ThrowsAnyAsync<ArgumentException>(() => service.LoginAsync(
            new LoginRequest("member@example.com", "StrongPassword!2026", "body", new string('D', 65)),
            longUserAgent));
    }

    [Fact]
    public async Task Login_CreatesIndependentSessionsForTwoDevices()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        await RegisterViaInvitationAsync(
            context, service, "member", "member@example.com", "StrongPassword!2026");

        var phone = await service.LoginAsync(new LoginRequest(
            "member@example.com", "StrongPassword!2026", "body", "Phone"));
        var browser = await service.LoginAsync(new LoginRequest(
            "member@example.com", "StrongPassword!2026", "cookie", "Browser"));

        Assert.NotEqual(phone.SessionId, browser.SessionId);
        Assert.NotEqual(phone.RefreshToken, browser.RefreshToken);
        Assert.Equal(3, await context.UserSessions.CountAsync(session => session.RevokedAt == null));
    }

    [Fact]
    public async Task Login_AcceptsNormalizedUsernameOrEmailIdentifier()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        await RegisterViaInvitationAsync(
            context, service, "member.user", "member@example.com", "StrongPassword!2026");

        var usernameLogin = await service.LoginAsync(new LoginRequest(
            "  Ｍember.User  ", "StrongPassword!2026"));
        var emailLogin = await service.LoginAsync(new LoginRequest(
            "  MEMBER@EXAMPLE.COM  ", "StrongPassword!2026"));

        Assert.Equal("member.user", usernameLogin.User.Username);
        Assert.Equal("member@example.com", emailLogin.User.Email);
    }

    [Theory]
    [InlineData("member", "WrongPassword!2026")]
    [InlineData("missing", "StrongPassword!2026")]
    public async Task Login_UsesTheSameFailureForUnknownIdentifierOrWrongPassword(
        string identifier,
        string password)
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        await RegisterViaInvitationAsync(
            context, service, "member", "member@example.com", "StrongPassword!2026");

        var error = await Assert.ThrowsAsync<DomainUnauthorizedException>(() =>
            service.LoginAsync(new LoginRequest(identifier, password)));

        Assert.Equal("用户名/邮箱或密码错误", error.Message);
    }

    [Fact]
    public async Task Refresh_RotatesTokenAndRejectsStaleToken()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        var registered = await RegisterViaInvitationAsync(
            context, service, "member", "member@example.com", "StrongPassword!2026");

        var refreshed = await service.RefreshTokenAsync(
            new RefreshTokenRequest(registered.RefreshToken));

        Assert.Equal(registered.SessionId, refreshed.SessionId);
        Assert.NotEqual(registered.RefreshToken, refreshed.RefreshToken);
        await BackdateRotationAsync(context, AuthService.RefreshReplayWindow + TimeSpan.FromSeconds(1));
        await Assert.ThrowsAsync<DomainUnauthorizedException>(() =>
            service.RefreshTokenAsync(new RefreshTokenRequest(registered.RefreshToken)));
        Assert.False(await service.IsSessionActiveAsync(
            registered.User.Id,
            registered.SessionId));
    }

    [Fact]
    public async Task Refresh_AfterLostReply_ReturnsTheSameNewTokenAndKeepsTheSession()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        var registered = await RegisterViaInvitationAsync(
            context, service, "member", "member@example.com", "StrongPassword!2026");

        var lost = await service.RefreshTokenAsync(new RefreshTokenRequest(registered.RefreshToken));
        var retried = await service.RefreshTokenAsync(new RefreshTokenRequest(registered.RefreshToken));
        var retriedAgain = await service.RefreshTokenAsync(new RefreshTokenRequest(registered.RefreshToken));
        var next = await service.RefreshTokenAsync(new RefreshTokenRequest(retried.RefreshToken));

        Assert.Equal(lost.RefreshToken, retried.RefreshToken);
        Assert.Equal(lost.RefreshToken, retriedAgain.RefreshToken);
        Assert.NotEqual(retried.RefreshToken, next.RefreshToken);
        Assert.True(await service.IsSessionActiveAsync(registered.User.Id, registered.SessionId));
    }

    [Fact]
    public async Task Refresh_WithATokenReplacedTwice_IsRejected()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        var registered = await RegisterViaInvitationAsync(
            context, service, "member", "member@example.com", "StrongPassword!2026");
        var second = await service.RefreshTokenAsync(new RefreshTokenRequest(registered.RefreshToken));
        await service.RefreshTokenAsync(new RefreshTokenRequest(second.RefreshToken));

        await Assert.ThrowsAsync<DomainUnauthorizedException>(() =>
            service.RefreshTokenAsync(new RefreshTokenRequest(registered.RefreshToken)));
    }

    [Fact]
    public async Task Login_WithoutPassword_IsRejectedLikeAWrongPassword()
    {
        await using var context = CreateContext();
        var service = CreateService(context, new PasswordHasher());
        await RegisterViaInvitationAsync(
            context, service, "member", "member@example.com", "StrongPassword!2026");

        var known = await Assert.ThrowsAsync<DomainUnauthorizedException>(() =>
            service.LoginAsync(new LoginRequest("member", null!)));
        var unknown = await Assert.ThrowsAsync<DomainUnauthorizedException>(() =>
            service.LoginAsync(new LoginRequest("nobody", null!)));

        Assert.Equal(unknown.Message, known.Message);
    }

    [Fact]
    public async Task Logout_RevokesOnlyCurrentSession()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        var first = await RegisterViaInvitationAsync(
            context, service, "member", "member@example.com", "StrongPassword!2026");
        var second = await service.LoginAsync(new LoginRequest(
            "member@example.com", "StrongPassword!2026", "body", "Second"));

        Assert.True(await service.LogoutAsync(first.User.Id, first.SessionId));

        Assert.False(await service.IsSessionActiveAsync(first.User.Id, first.SessionId));
        Assert.True(await service.IsSessionActiveAsync(second.User.Id, second.SessionId));
    }

    [Fact]
    public async Task SessionOwner_CannotRevokeAnotherUsersSession()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        var first = await RegisterViaInvitationAsync(
            context, service, "first", "first@example.com", "StrongPassword!2026");
        var second = await RegisterViaInvitationAsync(
            context, service, "second", "second@example.com", "StrongPassword!2026");

        Assert.False(await service.RevokeSessionAsync(first.User.Id, second.SessionId));
        Assert.True(await service.IsSessionActiveAsync(second.User.Id, second.SessionId));
    }

    [Fact]
    public async Task ConcurrentRefresh_AllowsExactlyOneRotation()
    {
        var databaseName = Guid.NewGuid().ToString();
        var databaseRoot = new InMemoryDatabaseRoot();
        var seedOptions = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(databaseName, databaseRoot)
            .Options;
        AuthResponse registered;
        await using (var seedContext = new FollowDbContext(seedOptions))
        {
            registered = await RegisterViaInvitationAsync(
                seedContext,
                CreateService(seedContext),
                "member",
                "member@example.com",
                "StrongPassword!2026");
        }

        var interceptor = new CoordinatedSaveInterceptor(2);
        var concurrentOptions = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(databaseName, databaseRoot)
            .AddInterceptors(interceptor)
            .Options;
        await using var firstContext = new FollowDbContext(concurrentOptions);
        await using var secondContext = new FollowDbContext(concurrentOptions);
        var firstService = CreateService(firstContext);
        var secondService = CreateService(secondContext);

        var outcomes = await Task.WhenAll(
            CaptureRefresh(firstService, registered.RefreshToken),
            CaptureRefresh(secondService, registered.RefreshToken));

        Assert.Single(outcomes.OfType<AuthResponse>());
        Assert.Single(outcomes.OfType<InvalidOperationException>());
    }

    [Fact]
    public async Task ConcurrentRefreshAndLogout_AlwaysEndsRevoked()
    {
        var databaseName = Guid.NewGuid().ToString();
        var databaseRoot = new InMemoryDatabaseRoot();
        var seedOptions = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(databaseName, databaseRoot)
            .Options;
        AuthResponse registered;
        await using (var seedContext = new FollowDbContext(seedOptions))
        {
            registered = await RegisterViaInvitationAsync(
                seedContext,
                CreateService(seedContext),
                "member",
                "member@example.com",
                "StrongPassword!2026");
        }

        var interceptor = new CoordinatedSaveInterceptor(2);
        var concurrentOptions = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(databaseName, databaseRoot)
            .AddInterceptors(interceptor)
            .Options;
        await using var refreshContext = new FollowDbContext(concurrentOptions);
        await using var logoutContext = new FollowDbContext(concurrentOptions);
        var refreshService = CreateService(refreshContext);
        var logoutService = CreateService(logoutContext);

        await Task.WhenAll(
            CaptureRefresh(refreshService, registered.RefreshToken),
            logoutService.LogoutAsync(registered.User.Id, registered.SessionId));

        await using var verificationContext = new FollowDbContext(seedOptions);
        Assert.False(await CreateService(verificationContext).IsSessionActiveAsync(
            registered.User.Id,
            registered.SessionId));
    }

    private static FollowDbContext CreateContext()
    {
        var options = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options;

        return new FollowDbContext(options);
    }

    [Fact]
    public async Task PublicRegistrationEndpoint_IsDisabledAndConfigReportsClosed()
    {
        await using var context = CreateContext();
        var builder = WebApplication.CreateBuilder();
        builder.WebHost.UseUrls("http://127.0.0.1:0");
        builder.Services.AddSingleton<IInvitationService>(new InvitationService(context));
        builder.Services.AddSingleton<IAuthService>(CreateService(context));
        builder.Services.AddSingleton<AuthCookieManager>();
        builder.Services.AddAuthorization();
        builder.Services.AddFollowRateLimiting(builder.Configuration);
        await using var app = builder.Build();
        app.UseRateLimiter();
        app.MapAuthEndpoints();
        await app.StartAsync();
        using var client = new HttpClient { BaseAddress = new Uri(app.Urls.Single()) };

        var authConfig = await client.GetFromJsonAsync<AuthConfigDto>("/api/auth/config");
        Assert.False(authConfig?.RegistrationEnabled);
        using var response = await client.PostAsJsonAsync("/api/auth/register", new
        {
            username = "family.member",
            email = "family@example.test",
            password = "family-password"
        });

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
        Assert.Equal(0, await context.Users.CountAsync());
    }

    [Fact]
    public async Task PasswordChangeRetainsCurrentSessionAndAdminResetRevokesAll()
    {
        await using var context = CreateContext();
        var service = CreateService(context);
        var initial = await RegisterViaInvitationAsync(
            context, service, "family.member", "family@example.test", "first-password");
        var other = await service.LoginAsync(new("family.member", "first-password"));

        await Assert.ThrowsAsync<DomainValidationException>(() => service.ChangePasswordAsync(
            initial.User.Id, initial.SessionId, new("incorrect", "second-password")));
        Assert.True(await service.IsSessionActiveAsync(initial.User.Id, other.SessionId));

        await service.ChangePasswordAsync(initial.User.Id, initial.SessionId, new("first-password", "second-password"));
        Assert.True(await service.IsSessionActiveAsync(initial.User.Id, initial.SessionId));
        Assert.False(await service.IsSessionActiveAsync(initial.User.Id, other.SessionId));
        await Assert.ThrowsAsync<DomainUnauthorizedException>(() => service.RefreshTokenAsync(new(other.RefreshToken)));
        await Assert.ThrowsAsync<DomainUnauthorizedException>(() => service.LoginAsync(new("family.member", "first-password")));

        Assert.True(await service.ResetMemberPasswordAsync(initial.User.Id, "third-password"));
        Assert.False(await service.IsSessionActiveAsync(initial.User.Id, initial.SessionId));
        await Assert.ThrowsAsync<DomainUnauthorizedException>(() => service.LoginAsync(new("family.member", "second-password")));
        Assert.Equal(initial.User.Id, (await service.LoginAsync(new("family.member", "third-password"))).User.Id);
    }

    private static async Task<AuthResponse> RegisterViaInvitationAsync(
        FollowDbContext context,
        AuthService service,
        string username,
        string email,
        string password,
        string? deviceName = null,
        string? userAgent = null)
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
            .IssueAsync(admin.Id, new InvitationIssueRequest());
        return await service.AcceptInvitationAsync(
            new InvitationAcceptRequest(issued.Token, username, email, password, deviceName),
            userAgent);
    }

    private static AuthService CreateService(
        FollowDbContext context,
        IPasswordHasher? passwordHasher = null)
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
            passwordHasher ?? new TestPasswordHasher(),
            new TestJwtService(),
            new RefreshTokenProtector(configuration),
            configuration,
            new InvitationService(context));
    }

    private static async Task BackdateRotationAsync(FollowDbContext context, TimeSpan age)
    {
        var session = await context.UserSessions.SingleAsync();
        session.RotatedAt = DateTime.UtcNow - age;
        await context.SaveChangesAsync();
    }

    private static async Task<object> CaptureRefresh(
        AuthService service,
        string? refreshToken)
    {
        try
        {
            return await service.RefreshTokenAsync(new RefreshTokenRequest(refreshToken));
        }
        catch (Exception exception)
        {
            return exception;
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

    private sealed class CoordinatedSaveInterceptor : SaveChangesInterceptor
    {
        private readonly int _participantCount;
        private readonly TaskCompletionSource _allReady = new(
            TaskCreationOptions.RunContinuationsAsynchronously);
        private int _readyCount;

        public CoordinatedSaveInterceptor(int participantCount)
        {
            _participantCount = participantCount;
        }

        public override async ValueTask<InterceptionResult<int>> SavingChangesAsync(
            DbContextEventData eventData,
            InterceptionResult<int> result,
            CancellationToken cancellationToken = default)
        {
            if (Interlocked.Increment(ref _readyCount) == _participantCount)
                _allReady.TrySetResult();

            await _allReady.Task.WaitAsync(cancellationToken);
            return result;
        }
    }
}
