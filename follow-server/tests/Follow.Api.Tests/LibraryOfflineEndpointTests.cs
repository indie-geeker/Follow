using System.Runtime.CompilerServices;
using System.Text.Json;
using Follow.Api.Endpoints;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.Extensions.DependencyInjection;

namespace Follow.Api.Tests;

public sealed class LibraryOfflineEndpointTests
{
    [Theory]
    [InlineData("GET")]
    [InlineData("HEAD")]
    public async Task StreamTrack_WhenLibraryIsOffline_AnswersARecognizable503(string method)
    {
        var builder = WebApplication.CreateBuilder();
        builder.Services.AddAuthorization();
        builder.Services.AddSingleton<ITrackService>(_ => null!);
        builder.Services.AddSingleton<ITrackMediaResolver>(new OfflineResolver());
        builder.Services.AddSingleton<IMusicImportService>(_ => null!);
        builder.Services.AddSingleton<IStorageService>(new UnusedStorage());
        builder.Services.AddSingleton(new MusicImportRuntimeSettings());
        builder.Services.AddSingleton(new AudioFingerprintCapabilityState());
        builder.Services.AddSingleton(_ =>
            (AudioTranscodeCache)RuntimeHelpers.GetUninitializedObject(typeof(AudioTranscodeCache)));
        var app = builder.Build();
        app.MapTrackEndpoints();
        var endpoint = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .OfType<RouteEndpoint>()
            .First(candidate => candidate.RoutePattern.RawText == "/api/tracks/{id:guid}/stream" &&
                candidate.Metadata.GetMetadata<IHttpMethodMetadata>()!.HttpMethods.Contains(method));

        var context = new DefaultHttpContext { RequestServices = app.Services };
        context.Request.Method = method;
        context.Request.RouteValues["id"] = Guid.NewGuid().ToString();
        context.Response.Body = new MemoryStream();
        await endpoint.RequestDelegate!(context);

        Assert.Equal(StatusCodes.Status503ServiceUnavailable, context.Response.StatusCode);
        Assert.Equal("LIBRARY_OFFLINE", context.Response.Headers["X-Follow-Error"]);
        context.Response.Body.Position = 0;
        using var body = await JsonDocument.ParseAsync(context.Response.Body);
        Assert.Equal("LIBRARY_OFFLINE", body.RootElement.GetProperty("errorCode").GetString());
    }

    private sealed class OfflineResolver : ITrackMediaResolver
    {
        public Task<TrackAudioMedia?> ResolveAudioAsync(Guid trackId, CancellationToken cancellationToken = default) =>
            throw new LibraryOfflineException();
    }

    private sealed class UnusedStorage : IStorageService
    {
        public Task WriteObjectAsync(string objectPath, Stream source, long length, string contentType, CancellationToken cancellationToken = default) =>
            throw new NotSupportedException();
        public Task<string> UploadFileAsync(Stream fileStream, string fileName, string contentType, string? folder = null) =>
            throw new NotSupportedException();
        public Task<StorageObjectMetadata?> GetObjectMetadataAsync(string filePath, CancellationToken cancellationToken = default) =>
            throw new NotSupportedException();
        public Task CopyRangeToAsync(string filePath, long offset, long length, Stream destination, CancellationToken cancellationToken = default) =>
            throw new NotSupportedException();
        public Task<bool> DeleteFileAsync(string filePath) => throw new NotSupportedException();
    }
}
