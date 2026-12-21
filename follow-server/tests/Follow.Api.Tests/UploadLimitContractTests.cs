using Follow.Api.Endpoints;
using Follow.Api.Uploads;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Routing;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;

namespace Follow.Api.Tests;

public class UploadLimitContractTests
{
    [Fact]
    public void GlobalDefaultIsTenMegabytesAndAudioEndpointsUseFiveHundredMegabytes()
    {
        var services = new ServiceCollection();

        services.AddFollowUploadLimits();

        using var provider = services.BuildServiceProvider();
        var formOptions = provider.GetRequiredService<IOptions<FormOptions>>().Value;
        Assert.Equal(10L * 1024 * 1024, UploadLimitConfiguration.DefaultMaxRequestBodyBytes);
        Assert.Equal(500L * 1024 * 1024, UploadLimitConfiguration.MaxRequestBodyBytes);
        Assert.Equal(UploadLimitConfiguration.MaxRequestBodyBytes, formOptions.MultipartBodyLengthLimit);

        var builder = WebApplication.CreateBuilder();
        builder.WebHost.ConfigureFollowUploadLimits();
        builder.Services.AddAuthorization();
        builder.Services.AddSingleton<ITrackService>(_ => null!);
        builder.Services.AddSingleton<ITrackMediaResolver>(_ => null!);
        builder.Services.AddSingleton<IStorageService>(_ => null!);
        builder.Services.AddSingleton<IMusicImportService>(_ => null!);
        builder.Services.AddSingleton<IMusicImportPreviewService>(_ => null!);
        builder.Services.AddSingleton<IMusicImportReviewService>(_ => null!);
        builder.Services.AddSingleton<MusicImportRuntimeSettings>();
        builder.Services.AddSingleton<AudioFingerprintCapabilityState>();
        builder.Services.AddSingleton<MusicImportDirectoryBrowser>(_ => null!);
        builder.Services.AddSingleton<MusicImportFolderUploadService>(_ => null!);
        using var app = builder.Build();
        var kestrel = app.Services.GetRequiredService<IOptions<KestrelServerOptions>>().Value;
        Assert.Equal(UploadLimitConfiguration.DefaultMaxRequestBodyBytes, kestrel.Limits.MaxRequestBodySize);

        app.MapTrackEndpoints();
        app.MapMusicImportEndpoints();
        app.MapMusicImportFolderUploadEndpoints();

        var endpoints = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .OfType<RouteEndpoint>()
            .ToArray();

        AssertMaxBodySize(endpoints, "/api/tracks/upload", UploadLimitConfiguration.MaxRequestBodyBytes);
        AssertMaxBodySize(endpoints, "/api/admin/music-imports/uploads", UploadLimitConfiguration.MaxRequestBodyBytes);
        AssertMaxBodySize(
            endpoints,
            "/api/admin/music-imports/folder-uploads/{id:guid}/files/{fileId:guid}/parts/{partNumber:int}",
            UploadLimitConfiguration.MaxRequestBodyBytes);

        var ordinaryEndpoint = endpoints.Single(endpoint => endpoint.RoutePattern.RawText == "/api/tracks/");
        Assert.Null(ordinaryEndpoint.Metadata.GetMetadata<RequestBodySizeLimitMetadata>());
    }

    [Fact]
    public async Task EndpointRequestBodySizeMiddleware_AppliesEndpointMetadataLimit()
    {
        var appBuilder = new ApplicationBuilder(new ServiceCollection().BuildServiceProvider());
        appBuilder.UseEndpointRequestBodySizeLimits();
        long? observedLimit = null;
        appBuilder.Run(context =>
        {
            observedLimit = context.Features.Get<IHttpMaxRequestBodySizeFeature>()?.MaxRequestBodySize;
            return Task.CompletedTask;
        });
        var pipeline = appBuilder.Build();

        var context = new DefaultHttpContext();
        var feature = new TestMaxBodySizeFeature { MaxRequestBodySize = UploadLimitConfiguration.DefaultMaxRequestBodyBytes };
        context.Features.Set<IHttpMaxRequestBodySizeFeature>(feature);
        context.SetEndpoint(new Endpoint(
            _ => Task.CompletedTask,
            new EndpointMetadataCollection(new RequestBodySizeLimitMetadata(UploadLimitConfiguration.MaxRequestBodyBytes)),
            "audio-upload"));

        await pipeline(context);

        Assert.Equal(UploadLimitConfiguration.MaxRequestBodyBytes, observedLimit);
    }

    [Fact]
    public void Program_ConfiguresKestrelAndFormUploadLimits()
    {
        var serverRoot = Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../"));
        var source = File.ReadAllText(Path.Combine(serverRoot, "src/Follow.Api/Program.cs"));

        Assert.Contains("ConfigureFollowUploadLimits", source);
        Assert.Contains("AddFollowUploadLimits", source);
        Assert.Contains("UseEndpointRequestBodySizeLimits", source);
    }

    private static void AssertMaxBodySize(
        RouteEndpoint[] endpoints,
        string routePattern,
        long expectedBytes)
    {
        var endpoint = endpoints.Single(candidate => candidate.RoutePattern.RawText == routePattern);
        var metadata = endpoint.Metadata.GetMetadata<RequestBodySizeLimitMetadata>();
        Assert.NotNull(metadata);
        Assert.Equal(expectedBytes, metadata.MaxRequestBodySize);
    }

    private sealed class TestMaxBodySizeFeature : IHttpMaxRequestBodySizeFeature
    {
        public bool IsReadOnly => false;
        public long? MaxRequestBodySize { get; set; }
    }
}
