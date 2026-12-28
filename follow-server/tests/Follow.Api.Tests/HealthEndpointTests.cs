using System.Diagnostics;
using System.Text.Json;
using Follow.Api.Endpoints;
using Follow.Core.Interfaces;
using Follow.Core.Models;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Follow.Api.Tests;

public sealed class HealthEndpointTests
{
    private static readonly LibraryRuntimeSettings DirectWithoutDrive = new()
    {
        Mode = LibraryModeKind.Direct,
        DirectRoot = Path.Combine(Path.GetTempPath(), $"follow-absent-{Guid.NewGuid():N}")
    };

    [Fact]
    public async Task Ready_WhenEveryDependencyResponds()
    {
        var (status, body) = await GetReadinessAsync();

        Assert.Equal(StatusCodes.Status200OK, status);
        Assert.Equal("ready", body.GetProperty("status").GetString());
        Assert.Equal("1.6.1", body.GetProperty("fingerprintVersion").GetString());
    }

    [Fact]
    public async Task NotReady_WhenDatabaseIsUnreachable() =>
        AssertNotReady("DATABASE_UNAVAILABLE", await GetReadinessAsync(databaseReachable: false));

    [Fact]
    public async Task NotReady_WhenStorageFails() =>
        AssertNotReady("STORAGE_UNAVAILABLE", await GetReadinessAsync(
            storage: new ProbeStorage(_ => throw new HttpRequestException("offline"))));

    [Fact]
    public async Task NotReady_WhenStorageStalls_AnswersBeforeTheContainerCheckGivesUp()
    {
        var elapsed = Stopwatch.StartNew();
        var result = await GetReadinessAsync(storage: new ProbeStorage(async _ =>
        {
            await Task.Delay(TimeSpan.FromSeconds(30), CancellationToken.None);
            return null;
        }));

        AssertNotReady("STORAGE_UNAVAILABLE", result);
        Assert.True(elapsed.Elapsed < TimeSpan.FromSeconds(5), $"Took {elapsed.Elapsed}.");
    }

    [Fact]
    public async Task NotReady_WhenManagedModeHasNoFingerprintRuntime() =>
        AssertNotReady("FINGERPRINT_NOT_CHECKED", await GetReadinessAsync(fingerprintAvailable: false));

    [Fact]
    public async Task NotReady_WhenDirectLibraryIsMissing() =>
        AssertNotReady("DIRECT_LIBRARY_UNAVAILABLE", await GetReadinessAsync(library: DirectWithoutDrive));

    private static void AssertNotReady(string errorCode, (int Status, JsonElement Body) result)
    {
        Assert.Equal(StatusCodes.Status503ServiceUnavailable, result.Status);
        Assert.Equal("not-ready", result.Body.GetProperty("status").GetString());
        Assert.Equal(errorCode, result.Body.GetProperty("errorCode").GetString());
    }

    private static async Task<(int Status, JsonElement Body)> GetReadinessAsync(
        bool databaseReachable = true,
        IStorageService? storage = null,
        bool fingerprintAvailable = true,
        LibraryRuntimeSettings? library = null)
    {
        var databaseOptions = new DbContextOptionsBuilder<FollowDbContext>();
        if (databaseReachable)
            databaseOptions.UseInMemoryDatabase(Guid.NewGuid().ToString());
        else
            databaseOptions.UseNpgsql("Host=127.0.0.1;Port=1;Database=follow;Username=follow;Password=follow");
        await using var database = new FollowDbContext(databaseOptions.Options);

        var fingerprint = new AudioFingerprintCapabilityState();
        if (fingerprintAvailable)
            fingerprint.Update(new AudioFingerprintCapability(true, "1.6.1", 2, null, null));

        var builder = WebApplication.CreateBuilder();
        builder.Services.AddSingleton(database);
        builder.Services.AddSingleton(storage ?? new ProbeStorage(_ => Task.FromResult<StorageObjectMetadata?>(null)));
        builder.Services.AddSingleton(fingerprint);
        builder.Services.AddSingleton(library ?? new LibraryRuntimeSettings());
        await using var app = builder.Build();
        app.MapHealthEndpoints();
        var endpoint = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .OfType<RouteEndpoint>()
            .Single(candidate => candidate.RoutePattern.RawText == "/health/ready");

        var context = new DefaultHttpContext { RequestServices = app.Services };
        context.Request.Method = HttpMethods.Get;
        context.Response.Body = new MemoryStream();
        await endpoint.RequestDelegate!(context);

        context.Response.Body.Position = 0;
        using var body = await JsonDocument.ParseAsync(context.Response.Body);
        return (context.Response.StatusCode, body.RootElement.Clone());
    }

    private sealed class ProbeStorage(Func<CancellationToken, Task<StorageObjectMetadata?>> probe) : IStorageService
    {
        public Task<StorageObjectMetadata?> GetObjectMetadataAsync(string filePath, CancellationToken cancellationToken = default) =>
            probe(cancellationToken);
        public Task WriteObjectAsync(string objectPath, Stream source, long length, string contentType, CancellationToken cancellationToken = default) =>
            throw new NotSupportedException();
        public Task<string> UploadFileAsync(Stream fileStream, string fileName, string contentType, string? folder = null) =>
            throw new NotSupportedException();
        public Task CopyRangeToAsync(string filePath, long offset, long length, Stream destination, CancellationToken cancellationToken = default) =>
            throw new NotSupportedException();
        public Task<bool> DeleteFileAsync(string filePath) => throw new NotSupportedException();
    }
}
