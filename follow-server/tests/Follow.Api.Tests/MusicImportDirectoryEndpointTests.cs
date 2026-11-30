using System.Net;
using System.Net.Http.Json;
using System.Security.Claims;
using System.Text.Encodings.Web;
using Follow.Api.Endpoints;
using Follow.Api.Middleware;
using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Core.Models;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Follow.Shared.DTOs;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Follow.Api.Tests;

public class MusicImportDirectoryEndpointTests
{
    [Fact]
    public async Task DirectoryEndpoint_EnforcesAdminAndHandlesInvalidOrUnavailableDirectories()
    {
        using var source = new TemporaryDirectory();
        Directory.CreateDirectory(Path.Combine(source.Path, "无损", "古典"));
        await using var app = CreateApp(MusicImportScannerTests.EnabledSettings(source.Path));
        await app.StartAsync();
        using var client = Client(app);
        const string route = "/api/admin/music-imports/directories";
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync(route)).StatusCode);
        client.DefaultRequestHeaders.Add("X-Test-Role", Roles.Member);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.GetAsync(route)).StatusCode);
        client.DefaultRequestHeaders.Remove("X-Test-Role");
        client.DefaultRequestHeaders.Add("X-Test-Role", Roles.Admin);
        var root = await client.GetFromJsonAsync<MusicImportDirectoryPageDto>(route);
        Assert.Equal("无损", Assert.Single(root!.Directories).RelativePath);
        var child = await client.GetFromJsonAsync<MusicImportDirectoryPageDto>(
            $"{route}?relativeDirectory={Uri.EscapeDataString("无损")}");
        Assert.Equal("无损/古典", Assert.Single(child!.Directories).RelativePath);
        Assert.Equal(HttpStatusCode.BadRequest,
            (await client.GetAsync($"{route}?relativeDirectory=..%2Foutside")).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await client.GetAsync($"{route}?pageSize=101")).StatusCode);
        Assert.Equal(HttpStatusCode.NotFound, (await client.GetAsync($"{route}?relativeDirectory=missing")).StatusCode);
    }

    [Fact]
    public async Task DirectoryEndpoint_WhenDisabledReturnsConfigurationError()
    {
        await using var app = CreateApp(new MusicImportRuntimeSettings());
        await app.StartAsync();
        using var client = Client(app);
        client.DefaultRequestHeaders.Add("X-Test-Role", Roles.Admin);
        var response = await client.GetAsync("/api/admin/music-imports/directories");
        Assert.Equal(HttpStatusCode.Conflict, response.StatusCode);
        Assert.Contains("音乐根目录", await response.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task SelectedDirectory_CreatesIdempotentTaskAndScansOnlyThatSubtree()
    {
        using var source = new TemporaryDirectory();
        Directory.CreateDirectory(Path.Combine(source.Path, "无损", "古典"));
        await File.WriteAllBytesAsync(Path.Combine(source.Path, "outside.mp3"), [1]);
        await File.WriteAllBytesAsync(Path.Combine(source.Path, "无损", "inside.flac"), [2]);
        await File.WriteAllBytesAsync(Path.Combine(source.Path, "无损", "古典", "nested.mp3"), [3]);
        await using var app = CreateApp(MusicImportScannerTests.EnabledSettings(source.Path));
        await app.StartAsync();
        using var client = Client(app);
        client.DefaultRequestHeaders.Add("X-Test-Role", Roles.Admin);
        var root = await client.GetFromJsonAsync<MusicImportDirectoryPageDto>("/api/admin/music-imports/directories");
        var request = new CreateMusicImportRequest("directory-selection", Assert.Single(root!.Directories).RelativePath);
        var created = await client.PostAsJsonAsync("/api/admin/music-imports", request);
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        var task = (await created.Content.ReadFromJsonAsync<MusicImportBatchDto>())!;
        var duplicate = await client.PostAsJsonAsync("/api/admin/music-imports", request);
        Assert.Equal(task.Id, (await duplicate.Content.ReadFromJsonAsync<MusicImportBatchDto>())!.Id);

        await using var scope = app.Services.CreateAsyncScope();
        var context = scope.ServiceProvider.GetRequiredService<FollowDbContext>();
        var batch = await context.MusicImportBatches.SingleAsync();
        batch.Status = MusicImportBatchStatus.Scanning;
        await context.SaveChangesAsync();
        await scope.ServiceProvider.GetRequiredService<MusicImportScanner>().ScanAsync(task.Id);
        Assert.Equal(MusicImportBatchStatus.Ready, batch.Status);
        Assert.Equal(new[] { "无损/inside.flac", "无损/古典/nested.mp3" },
            await context.MusicImportItems.OrderBy(item => item.RelativePath).Select(item => item.RelativePath).ToArrayAsync());
        Assert.Empty(await context.Tracks.ToListAsync());
    }

    private static WebApplication CreateApp(MusicImportRuntimeSettings settings)
    {
        var builder = WebApplication.CreateBuilder();
        builder.WebHost.UseUrls("http://127.0.0.1:0");
        builder.Logging.SetMinimumLevel(LogLevel.Warning);
        builder.Services.AddAuthentication("DirectoryTest")
            .AddScheme<AuthenticationSchemeOptions, DirectoryTestAuthentication>("DirectoryTest", _ => { });
        builder.Services.AddAuthorizationBuilder().AddPolicy(Policies.AdminOnly, policy => policy.RequireRole(Roles.Admin));
        builder.Services.AddTransient<GlobalExceptionHandler>();
        builder.Services.AddSingleton(settings);
        builder.Services.AddSingleton<MusicImportDirectoryBrowser>();
        var fingerprint = new AudioFingerprintCapabilityState();
        fingerprint.Update(new AudioFingerprintCapability(true, "1.6.1", 2, null, null));
        builder.Services.AddSingleton(fingerprint);
        var database = Guid.NewGuid().ToString();
        builder.Services.AddDbContext<FollowDbContext>(options => options.UseInMemoryDatabase(database));
        builder.Services.AddScoped<IMusicImportService, MusicImportService>();
        builder.Services.AddScoped<MusicImportScanner>();
        builder.Services.AddSingleton<IMusicImportPreviewService>(_ => null!);
        builder.Services.AddSingleton<IMusicImportReviewService>(_ => null!);
        var app = builder.Build();
        app.UseMiddleware<GlobalExceptionHandler>();
        app.UseAuthentication();
        app.UseAuthorization();
        app.MapMusicImportEndpoints();
        return app;
    }

    private static HttpClient Client(WebApplication app) => new()
    {
        BaseAddress = new Uri(app.Services.GetRequiredService<IServer>()
            .Features.Get<IServerAddressesFeature>()!.Addresses.Single())
    };

    private sealed class DirectoryTestAuthentication(
        IOptionsMonitor<AuthenticationSchemeOptions> options,
        ILoggerFactory logger,
        UrlEncoder encoder) : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
    {
        protected override Task<AuthenticateResult> HandleAuthenticateAsync()
        {
            var role = Request.Headers["X-Test-Role"].ToString();
            if (role.Length == 0) return Task.FromResult(AuthenticateResult.NoResult());
            var user = new ClaimsPrincipal(new ClaimsIdentity([
                new Claim(ClaimTypes.NameIdentifier, "00000000-0000-0000-0000-000000000001"),
                new Claim(ClaimTypes.Role, role)
            ], Scheme.Name));
            return Task.FromResult(AuthenticateResult.Success(new AuthenticationTicket(user, Scheme.Name)));
        }
    }
}
