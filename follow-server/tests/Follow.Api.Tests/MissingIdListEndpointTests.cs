using System.Security.Claims;
using Follow.Api.Endpoints;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

namespace Follow.Api.Tests;

public class MissingIdListEndpointTests
{
    [Theory]
    [InlineData("ReorderTracks", "{}")]
    [InlineData("ReorderTracks", """{"trackIds":null}""")]
    [InlineData("SetTrackTags", "{}")]
    [InlineData("SetTrackTags", """{"tagIds":null}""")]
    public async Task MissingIdList_IsABadRequest(string endpointName, string json)
    {
        var settings = new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = Path.GetTempPath() };
        var storage = new LocalFileStorageService(settings, NullLogger<LocalFileStorageService>.Instance);
        await using var database = new FollowDbContext(new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString()).Options);
        var builder = WebApplication.CreateBuilder();
        builder.Services.AddAuthorization();
        builder.Services.AddSingleton<ITrackService>(ServiceFactory.CreateTrackService(database));
        builder.Services.AddSingleton<IPlaylistService>(new PlaylistService(database));
        builder.Services.AddSingleton<ITrackMediaResolver>(_ => null!);
        builder.Services.AddSingleton<IMusicImportService>(_ => null!);
        builder.Services.AddSingleton<IStorageService>(storage);
        builder.Services.AddSingleton(new MusicImportRuntimeSettings());
        builder.Services.AddSingleton(new AudioFingerprintCapabilityState());
        builder.Services.AddSingleton(new AudioTranscodeCache(Options.Create(new TranscodingOptions()),
            settings, new LibraryRuntimeSettings(), storage, NullLogger<AudioTranscodeCache>.Instance));
        await using var app = builder.Build();
        app.MapTrackEndpoints();
        app.MapPlaylistEndpoints();
        var endpoint = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .Single(candidate => candidate.Metadata.GetMetadata<IEndpointNameMetadata>()?.EndpointName == endpointName);

        var body = System.Text.Encoding.UTF8.GetBytes(json);
        var context = new DefaultHttpContext { RequestServices = app.Services };
        context.Features.Set<IHttpRequestBodyDetectionFeature>(new HasBody());
        context.Request.Method = HttpMethods.Put;
        context.Request.RouteValues["id"] = Guid.NewGuid().ToString();
        context.Request.ContentType = "application/json";
        context.Request.ContentLength = body.Length;
        context.Request.Body = new MemoryStream(body);
        context.Response.Body = new MemoryStream();
        context.User = new ClaimsPrincipal(new ClaimsIdentity(
            [new Claim(ClaimTypes.NameIdentifier, Guid.NewGuid().ToString())], "test"));
        await endpoint.RequestDelegate!(context);

        Assert.Equal(StatusCodes.Status400BadRequest, context.Response.StatusCode);
        context.Response.Body.Position = 0;
        Assert.Contains("Ids", await new StreamReader(context.Response.Body).ReadToEndAsync());
    }

    private sealed class HasBody : IHttpRequestBodyDetectionFeature
    {
        public bool CanHaveBody => true;
    }
}
