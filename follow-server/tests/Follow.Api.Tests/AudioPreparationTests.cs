using System.Security.Claims;
using System.Text;
using Follow.Api.Endpoints;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

namespace Follow.Api.Tests;

public sealed class AudioPreparationTests
{
    [Fact]
    public async Task PreparedTracks_AreConvertedInOrderAndThenPlayWithoutConverting()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync();
        var (b, c) = (host.Track("b"), host.Track("c"));

        host.Cache.Prepare("anna", [b, c], "medium");
        await host.UntilAsync(() => host.CachedFiles == 2);
        Assert.Equal(["b", "c"], host.Runs);

        await host.PlayAsync(b);
        host.Cache.Prepare("ben", [b, c, host.Track("d")], "medium");
        await host.UntilAsync(() => host.CachedFiles == 3);
        Assert.Equal(["b", "c", "d"], host.Runs);
    }

    [Fact]
    public async Task Preparation_GivesItsSlotToAListenerAndResumesAfterwards()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(slots: 1);
        var (b, tapped) = (host.Track("b"), host.Track("tapped"));

        host.Hold("b");
        host.Cache.Prepare("anna", [b], "medium");
        await host.UntilAsync(() => host.Runs.Length == 1);

        // Would time out if it had to wait for the held preparation.
        await host.PlayAsync(tapped);
        host.Release("b");
        await host.UntilAsync(() => host.CachedFiles == 2);
        Assert.Equal(["b", "tapped", "b"], host.Runs);
    }

    [Fact]
    public async Task Preparation_WaitsWhileAListenerIsWaiting()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(slots: 2);

        host.Hold("tapped");
        var playing = host.PlayAsync(host.Track("tapped"));
        await host.UntilAsync(() => host.Runs.Length == 1);
        host.Cache.Prepare("anna", [host.Track("b")], "medium");
        await Task.Delay(200);
        Assert.Equal(["tapped"], host.Runs);

        host.Release("tapped");
        await playing;
        await host.UntilAsync(() => host.CachedFiles == 2);
    }

    [Fact]
    public async Task Preparation_IsJoinedByItsListenerAndSurvivesThemLeaving()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(slots: 1, graceSeconds: 0);
        var b = host.Track("b");

        host.Hold("b");
        host.Cache.Prepare("anna", [b], "medium");
        await host.UntilAsync(() => host.Runs.Length == 1);
        using (var leaving = new CancellationTokenSource(100))
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
                host.Cache.OpenAsync(b, "medium", leaving.Token));

        var playing = host.PlayAsync(b);
        host.Release("b");
        await playing;
        Assert.Equal(["b"], host.Runs);
    }

    [Fact]
    public async Task NewRequest_ReplacesOnlyTheSameListenersWaitingTracks()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync();

        host.Hold("b");
        host.Cache.Prepare("anna", [host.Track("b"), host.Track("c")], "medium");
        await host.UntilAsync(() => host.Runs.Length == 1);
        host.Cache.Prepare("ben", [host.Track("x")], "medium");
        host.Cache.Prepare("anna", [host.Track("d")], "medium");
        host.Release("b");

        await host.UntilAsync(() => host.CachedFiles == 3);
        await Task.Delay(100);
        Assert.Equal(["b", "x", "d"], host.Runs);
    }

    [Fact]
    public async Task FailedPreparation_DoesNotStopTheNextOne()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync();
        var gone = host.Track("gone");
        File.Delete(gone.FullFilePath!);

        host.Cache.Prepare("anna", [gone, host.Track("c")], "medium");
        await host.UntilAsync(() => host.CachedFiles == 1);
        Assert.Equal("c", host.Runs[^1]);
    }

    [Theory]
    [InlineData(1, "medium", true, false, StatusCodes.Status202Accepted)]
    [InlineData(0, "medium", true, false, StatusCodes.Status202Accepted)]
    [InlineData(4, "medium", true, false, StatusCodes.Status400BadRequest)]
    [InlineData(1, "original", true, false, StatusCodes.Status400BadRequest)]
    [InlineData(1, null, true, false, StatusCodes.Status400BadRequest)]
    [InlineData(1, "medium", false, false, StatusCodes.Status401Unauthorized)]
    [InlineData(1, "medium", true, true, StatusCodes.Status503ServiceUnavailable)]
    public async Task Endpoint_ValidatesAndAnswersAtOnce(
        int count, string? quality, bool signedIn, bool offline, int expected)
    {
        var settings = new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = Path.GetTempPath() };
        var storage = new LocalFileStorageService(settings, NullLogger<LocalFileStorageService>.Instance);
        var builder = WebApplication.CreateBuilder();
        builder.Services.AddAuthorization();
        builder.Services.AddSingleton<ITrackService>(_ => null!);
        builder.Services.AddSingleton<ITrackMediaResolver>(new Resolver(offline));
        builder.Services.AddSingleton<IMusicImportService>(_ => null!);
        builder.Services.AddSingleton<IStorageService>(storage);
        builder.Services.AddSingleton(new MusicImportRuntimeSettings());
        builder.Services.AddSingleton(new AudioFingerprintCapabilityState());
        builder.Services.AddSingleton(new AudioTranscodeCache(Options.Create(new TranscodingOptions()),
            settings, new LibraryRuntimeSettings(), storage, NullLogger<AudioTranscodeCache>.Instance));
        await using var app = builder.Build();
        app.MapTrackEndpoints();
        var endpoint = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .OfType<RouteEndpoint>()
            .Single(candidate => candidate.RoutePattern.RawText == "/api/tracks/prepare");

        var ids = string.Join(',', Enumerable.Range(0, count).Select(_ => $"\"{Guid.NewGuid()}\""));
        var body = Encoding.UTF8.GetBytes(
            $$"""{"ids":[{{ids}}],"quality":{{(quality == null ? "null" : $"\"{quality}\"")}}}""");
        var context = new DefaultHttpContext { RequestServices = app.Services };
        context.Features.Set<Microsoft.AspNetCore.Http.Features.IHttpRequestBodyDetectionFeature>(new HasBody());
        context.Request.Method = "POST";
        context.Request.ContentType = "application/json";
        context.Request.ContentLength = body.Length;
        context.Request.Body = new MemoryStream(body);
        context.Response.Body = new MemoryStream();
        if (signedIn)
            context.User = new ClaimsPrincipal(new ClaimsIdentity(
                [new Claim(ClaimTypes.NameIdentifier, Guid.NewGuid().ToString())], "test"));
        await endpoint.RequestDelegate!(context);

        Assert.Equal(expected, context.Response.StatusCode);
        Assert.NotNull(endpoint.Metadata.GetMetadata<Microsoft.AspNetCore.Authorization.IAuthorizeData>());
    }

    private sealed class HasBody : Microsoft.AspNetCore.Http.Features.IHttpRequestBodyDetectionFeature
    {
        public bool CanHaveBody => true;
    }

    private sealed class Resolver(bool offline) : ITrackMediaResolver
    {
        public Task<TrackAudioMedia?> ResolveAudioAsync(Guid trackId, CancellationToken cancellationToken = default) =>
            offline ? throw new LibraryOfflineException() : Task.FromResult<TrackAudioMedia?>(null);
    }

    /// <summary>A cache with a stand-in for ffmpeg that logs each run and can be held in the middle.</summary>
    private sealed class Host : IAsyncDisposable
    {
        private readonly string _root;
        private readonly CancellationTokenSource _deadline = new(TimeSpan.FromSeconds(20));

        public AudioTranscodeCache Cache { get; private init; } = null!;
        public int CachedFiles => Directory.EnumerateFiles(Path.Combine(_root, "cache"), "*.m4a").Count();
        public string[] Runs => File.Exists(Path.Combine(_root, "runs"))
            ? File.ReadAllLines(Path.Combine(_root, "runs"))
            : [];

        public static async Task<Host> StartAsync(int slots = 2, int graceSeconds = 15)
        {
            var root = Directory.CreateTempSubdirectory("follow-prepare-").FullName;
            var ffmpeg = Path.Combine(root, "ffmpeg.sh");
            await File.WriteAllTextAsync(ffmpeg, $$"""
                #!/bin/sh
                if [ "$2" = "-encoders" ]; then echo " A..... aac  AAC"; exit 0; fi
                for arg in "$@"; do
                  if [ "$previous" = "-i" ]; then input=$arg; fi
                  previous=$arg
                done
                basename "$input" .wav >> "{{root}}/runs"
                while [ -e "$input.hold" ]; do sleep 0.02; done
                [ -e "$input" ] || exit 1
                printf 'FAKE' > "$arg"
                """);
            if (!OperatingSystem.IsWindows())
                File.SetUnixFileMode(ffmpeg, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
            var settings = new StorageRuntimeSettings
            {
                Provider = StorageProviderKind.Local, LocalRoot = Path.Combine(root, "storage")
            };
            var host = new Host(root)
            {
                Cache = new AudioTranscodeCache(Options.Create(new TranscodingOptions
                {
                    FfmpegExecutablePath = ffmpeg,
                    CacheDirectory = Path.Combine(root, "cache"),
                    MaxConcurrentJobs = slots,
                    DisconnectGraceSeconds = graceSeconds
                }), settings, new LibraryRuntimeSettings(),
                    new LocalFileStorageService(settings, NullLogger<LocalFileStorageService>.Instance),
                    NullLogger<AudioTranscodeCache>.Instance)
            };
            await host.Cache.StartAsync(CancellationToken.None);
            await host.UntilAsync(() => host.Cache.Available);
            return host;
        }

        private Host(string root) => _root = root;

        public TrackAudioMedia Track(string name)
        {
            var path = Path.Combine(_root, name + ".wav");
            if (!File.Exists(path)) File.WriteAllText(path, name);
            var info = new FileInfo(path);
            return new TrackAudioMedia(new Guid(System.Security.Cryptography.MD5.HashData(Encoding.UTF8.GetBytes(name))),
                AudioStorageKind.ExternalLibrary, "audio/wav", null, path, info.Length,
                $"{info.Length:x}-{info.LastWriteTimeUtc.Ticks:x}",
                new TrackAudioFacts("pcm", "wav", true, 44100, 16, 1, 705, 1000, null));
        }

        public void Hold(string name) => File.WriteAllText(Path.Combine(_root, name + ".wav.hold"), "");
        public void Release(string name) => File.Delete(Path.Combine(_root, name + ".wav.hold"));

        public async Task PlayAsync(TrackAudioMedia media)
        {
            var audio = await Cache.OpenAsync(media, "medium", _deadline.Token);
            await audio.Stream.DisposeAsync();
        }

        public async Task UntilAsync(Func<bool> done)
        {
            while (!done()) await Task.Delay(10, _deadline.Token);
        }

        public async ValueTask DisposeAsync()
        {
            await Cache.StopAsync(CancellationToken.None);
            Cache.Dispose();
            _deadline.Dispose();
            Directory.Delete(_root, recursive: true);
        }
    }
}
