using Follow.Api.Endpoints;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Follow.Shared.DTOs;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

namespace Follow.Api.Tests;

public sealed class AudioPrecacheTests
{
    public enum Mode { Minio, Local, Direct }

    [Theory]
    [InlineData(Mode.Minio)]
    [InlineData(Mode.Local)]
    [InlineData(Mode.Direct)]
    public async Task ListAndFavorites_AreConvertedInOrderOfImportance(Mode mode)
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(mode);
        var (listed, liked, loved) = (await host.AddAsync("listed"), await host.AddAsync("liked"), await host.AddAsync("loved"));
        await host.FavoriteAsync(liked, users: 1);
        await host.FavoriteAsync(loved, users: 2);
        await host.UseAsync(service => service.AddTracksAsync([listed], default));
        await host.UntilAsync(status => status.Precache.Counts.GetValueOrDefault("cached") == 1);

        await host.SaveAsync(favorites: true);
        await host.UntilAsync(status => status.Precache.Counts.GetValueOrDefault("cached") == 3 && status.Precache.State == "idle");
        Assert.Equal(["listed", "loved", "liked"], host.Runs);

        // MinIO sources are copied next to the cache for the conversion only; folders are read in place.
        Assert.Equal(mode == Mode.Minio, host.UsedTemporaryCopy);
        Assert.Empty(Directory.EnumerateFiles(host.CacheDirectory, "*.source"));
        var status = await host.StatusAsync();
        Assert.Equal(mode.ToString().ToLowerInvariant(), status.StorageMode);
        Assert.Equal((1, 2, 3), (status.Precache.ListedTracks, status.Precache.FavoriteTracks, status.Precache.TotalTracks));
    }

    [Fact]
    public async Task PrecachedFiles_OutliveWhateverWasPlayedMoreRecently()
    {
        if (OperatingSystem.IsWindows()) return;
        // Room for three of the stand-in's files.
        await using var host = await Host.StartAsync(Mode.Direct, limit: 3 * Host.OutputBytes);
        var kept = await host.AddAsync("kept", milliseconds: 1);
        await host.UseAsync(service => service.AddTracksAsync([kept], default));
        await host.UntilAsync(status => status.Precache.Counts.GetValueOrDefault("cached") == 1);
        var file = Assert.Single(host.CachedFiles);
        File.SetLastWriteTimeUtc(file, DateTime.UtcNow.AddDays(-30));

        foreach (var name in new[] { "a", "b", "c", "d" }) await host.PlayAsync(await host.AddAsync(name));
        Assert.Contains(file, host.CachedFiles);
        Assert.Equal(3, host.CachedFiles.Length);
    }

    [Fact]
    public async Task TracksBeyondTheBudget_AreReportedInsteadOfEvictingEachOther()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(Mode.Direct, limit: 10_000_000);
        // About 1.55 MB per minute at 192 kbps against a budget of 8 MB.
        var tracks = new List<Guid>();
        for (var index = 0; index < 4; index++) tracks.Add(await host.AddAsync($"t{index}", milliseconds: 120_000));
        await host.UseAsync(service => service.AddTracksAsync(tracks, default));
        await host.UntilAsync(status => status.Precache.State == "idle" && status.Precache.Counts.ContainsKey("no-space"));
        var status = await host.StatusAsync();
        Assert.Equal((2, 2), (status.Precache.Counts["cached"], status.Precache.Counts["no-space"]));
        Assert.Equal(["t0", "t1"], host.Runs);
    }

    [Theory]
    [InlineData(Mode.Direct, "library-offline", false)]
    [InlineData(Mode.Minio, "storage-unavailable", false)]
    [InlineData(Mode.Minio, "storage-unavailable", true)]
    public async Task SourceOutOfReach_PausesWithoutBlamingTheTracks(Mode mode, string expected, bool silent)
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(mode);
        host.Offline = true;
        host.Silent = silent;
        var track = await host.AddAsync("a");
        await host.UseAsync(service => service.AddTracksAsync([track], default));
        await host.UntilAsync(status => status.Precache.State == expected);
        Assert.Equal(1, (await host.StatusAsync()).Precache.Counts["pending"]);

        host.Offline = false;
        host.Worker.RequestCheck();
        await host.UntilAsync(status => status.Precache.Counts.GetValueOrDefault("cached") == 1);
    }

    [Fact]
    public async Task OneBrokenFile_IsReportedAndRetriedOnRequest()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(Mode.Local);
        var (broken, fine) = (await host.AddAsync("broken"), await host.AddAsync("fine"));
        host.Break("broken");
        await host.UseAsync(service => service.AddTracksAsync([broken, fine], default));
        await host.UntilAsync(status => status.Precache.State == "idle" &&
            status.Precache.Counts.GetValueOrDefault("failed") == 1 && status.Precache.Counts.GetValueOrDefault("cached") == 1);
        var page = await host.UseAsync(service => service.GetTracksAsync(1, 20, "failed", default));
        Assert.Equal(("broken", "转码失败"), (Assert.Single(page.Tracks).Title, page.Tracks[0].Error));

        host.Worker.RequestCheck();
        await Task.Delay(200);
        Assert.Equal(["broken", "fine"], host.Runs);
        host.Repair("broken");
        host.Worker.RequestCheck(retryFailed: true);
        await host.UntilAsync(status => status.Precache.Counts.GetValueOrDefault("cached") == 2);
    }

    [Fact]
    public async Task RemovedTrack_LosesItsProtectionAndMissingOrPlayableOnesNeedNoWork()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(Mode.Direct);
        var (gone, small) = (await host.AddAsync("gone"), await host.AddAsync("small", bitRateKbps: 128));
        host.Delete("gone");
        await host.UseAsync(service => service.AddTracksAsync([gone, small, Guid.NewGuid()], default));
        await host.UntilAsync(status => status.Precache.Counts.GetValueOrDefault("missing") == 1 &&
            status.Precache.Counts.GetValueOrDefault("not-needed") == 1);
        Assert.Empty(host.Runs);

        Assert.Equal(1, await host.UseAsync(service => service.RemoveTracksAsync(gone, default)));
        Assert.Equal(1, await host.UseAsync(service => service.RemoveTracksAsync(null, default)));
        Assert.Equal(0, (await host.StatusAsync()).Precache.TotalTracks);
    }

    [Fact]
    public async Task Settings_AreValidatedAndCanReturnToTheDeployment()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(Mode.Direct);
        await Assert.ThrowsAsync<DomainValidationException>(() => host.SaveAsync(limit: 1024));
        await Assert.ThrowsAsync<DomainValidationException>(() => host.SaveAsync(limit: long.MaxValue));
        await Assert.ThrowsAsync<DomainValidationException>(() => host.SaveAsync(qualities: []));
        await Assert.ThrowsAsync<DomainValidationException>(() => host.SaveAsync(qualities: ["original"]));

        await host.SaveAsync(limit: AudioCacheService.MinCacheBytes, qualities: ["low", "high"]);
        var status = await host.StatusAsync();
        Assert.Equal((AudioCacheService.MinCacheBytes, false), (status.MaxCacheBytes, status.UsesDefaultMaxCacheBytes));
        Assert.Equal(["low", "high"], status.Precache.Qualities);
        await host.UntilAsync(_ => host.Cache.MaxCacheBytes == AudioCacheService.MinCacheBytes);

        await host.SaveAsync(limit: null);
        await host.UntilAsync(status => status.UsesDefaultMaxCacheBytes && host.Cache.MaxCacheBytes == host.Cache.DefaultMaxCacheBytes);
    }

    [Fact]
    public async Task Listener_ComesBeforePrecaching()
    {
        if (OperatingSystem.IsWindows()) return;
        await using var host = await Host.StartAsync(Mode.Direct, slots: 1);
        var (background, tapped) = (await host.AddAsync("background"), await host.AddAsync("tapped"));
        host.Hold("background");
        await host.UseAsync(service => service.AddTracksAsync([background], default));
        await host.UntilAsync(_ => host.Runs.Length == 1);

        // Would time out if it had to wait for the held conversion.
        await host.PlayAsync(tapped);
        host.Release("background");
        await host.UntilAsync(status => status.Precache.Counts.GetValueOrDefault("cached") == 1);
        Assert.Equal(["background", "tapped", "background"], host.Runs);
    }

    [Fact]
    public async Task Endpoints_AreForAdministratorsOnly()
    {
        var builder = WebApplication.CreateBuilder();
        builder.Services.AddAuthorization();
        await using var app = builder.Build();
        app.MapAudioCacheEndpoints();
        var endpoints = ((IEndpointRouteBuilder)app).DataSources.SelectMany(source => source.Endpoints).ToArray();
        Assert.Equal(8, endpoints.Length);
        Assert.All(endpoints, endpoint =>
            Assert.Equal(Policies.AdminOnly, endpoint.Metadata.GetMetadata<IAuthorizeData>()?.Policy));
    }

    /// <summary>The real cache and worker over a stand-in for ffmpeg, in one of the three deployments.</summary>
    private sealed class Host : IAsyncDisposable
    {
        public const int OutputBytes = 100_000;
        private readonly string _root = Directory.CreateTempSubdirectory("follow-precache-").FullName;
        private readonly CancellationTokenSource _deadline = new(TimeSpan.FromSeconds(20));
        private Mode _mode;
        private ServiceProvider _services = null!;

        public bool Offline { get; set; }
        /// <summary>Offline means no answer at all instead of a refusal.</summary>
        public bool Silent { get; set; }
        public AudioTranscodeCache Cache { get; private set; } = null!;
        public AudioPrecacheWorker Worker { get; private set; } = null!;
        public string CacheDirectory => Path.Combine(_root, "cache");
        public string[] CachedFiles => Directory.GetFiles(CacheDirectory, "*.m4a");
        public bool UsedTemporaryCopy => File.ReadAllLines(Path.Combine(_root, "inputs")).All(line => line.EndsWith(".source"));
        /// <summary>The source's content is its name, which survives being copied.</summary>
        public string[] Runs => File.Exists(Path.Combine(_root, "runs")) ? File.ReadAllLines(Path.Combine(_root, "runs")) : [];
        private string Music => Path.Combine(_root, "storage", "tracks");

        public static async Task<Host> StartAsync(Mode mode, long limit = 1L << 30, int slots = 2)
        {
            var host = new Host { _mode = mode };
            Directory.CreateDirectory(host.Music);
            var ffmpeg = Path.Combine(host._root, "ffmpeg.sh");
            await File.WriteAllTextAsync(ffmpeg, $$"""
                #!/bin/sh
                if [ "$2" = "-encoders" ]; then echo " A..... aac  AAC"; exit 0; fi
                for arg in "$@"; do
                  if [ "$previous" = "-i" ]; then input=$arg; fi
                  previous=$arg
                done
                name=$(cat "$input")
                echo "$input" >> "{{host._root}}/inputs"
                echo "$name" >> "{{host._root}}/runs"
                while [ -e "{{host._root}}/$name.hold" ]; do sleep 0.02; done
                [ -e "{{host._root}}/$name.broken" ] && exit 1
                head -c {{OutputBytes}} /dev/zero > "$arg"
                """);
            if (!OperatingSystem.IsWindows())
                File.SetUnixFileMode(ffmpeg, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
            var settings = new StorageRuntimeSettings
            {
                Provider = mode == Mode.Minio ? StorageProviderKind.Minio : StorageProviderKind.Local,
                LocalRoot = Path.Combine(host._root, "storage")
            };
            var library = new LibraryRuntimeSettings
            {
                Mode = mode == Mode.Direct ? LibraryModeKind.Direct : LibraryModeKind.Managed,
                DirectRoot = mode == Mode.Direct ? host.Music : ""
            };
            var folder = new LocalFileStorageService(
                new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = settings.LocalRoot },
                NullLogger<LocalFileStorageService>.Instance);
            IStorageService storage = mode == Mode.Minio ? new ObjectStore(folder, host) : folder;
            host.Cache = new AudioTranscodeCache(Options.Create(new TranscodingOptions
            {
                FfmpegExecutablePath = ffmpeg, CacheDirectory = host.CacheDirectory,
                MaxCacheBytes = limit, MaxConcurrentJobs = slots
            }), settings, library, storage, NullLogger<AudioTranscodeCache>.Instance);
            var database = Guid.NewGuid().ToString();
            var services = new ServiceCollection();
            services.AddDbContext<FollowDbContext>(options => options.UseInMemoryDatabase(database));
            services.AddSingleton(settings).AddSingleton(library).AddSingleton(host.Cache);
            services.AddScoped<ITrackMediaResolver>(provider => new Resolver(
                new TrackMediaResolver(provider.GetRequiredService<FollowDbContext>(), library), host));
            services.AddScoped<AudioCacheService>();
            services.AddSingleton(provider => new AudioPrecacheWorker(provider.GetRequiredService<IServiceScopeFactory>(),
                host.Cache, settings, NullLogger<AudioPrecacheWorker>.Instance) { SourceTimeout = TimeSpan.FromMilliseconds(500) });
            host._services = services.BuildServiceProvider();
            host.Worker = host._services.GetRequiredService<AudioPrecacheWorker>();
            await host.Cache.StartAsync(CancellationToken.None);
            while (!host.Cache.Available) await Task.Delay(10, host._deadline.Token);
            await host.Worker.StartAsync(CancellationToken.None);
            return host;
        }

        public async Task<Guid> AddAsync(string name, int milliseconds = 1000, int? bitRateKbps = null)
        {
            var extension = bitRateKbps == null ? "wav" : "mp3";
            var path = Path.Combine(Music, $"{name}.{extension}");
            await File.WriteAllTextAsync(path, name);
            var info = new FileInfo(path);
            var track = new Track
            {
                Title = name, FilePath = $"tracks/{name}.{extension}", Format = extension, FileSizeBytes = info.Length,
                ExactDurationMilliseconds = milliseconds, IsLossless = bitRateKbps == null, BitRateKbps = bitRateKbps,
                AudioStorageKind = _mode == Mode.Direct ? AudioStorageKind.ExternalLibrary : AudioStorageKind.ManagedObject,
                ExternalRelativePath = _mode == Mode.Direct ? $"{name}.{extension}" : null
            };
            await using var scope = _services.CreateAsyncScope();
            var db = scope.ServiceProvider.GetRequiredService<FollowDbContext>();
            db.Tracks.Add(track);
            await db.SaveChangesAsync();
            return track.Id;
        }

        public async Task FavoriteAsync(Guid track, int users)
        {
            await using var scope = _services.CreateAsyncScope();
            var db = scope.ServiceProvider.GetRequiredService<FollowDbContext>();
            for (var index = 0; index < users; index++)
                db.Favorites.Add(new Favorite { TrackId = track, UserId = Guid.NewGuid() });
            await db.SaveChangesAsync();
        }

        public async Task PlayAsync(Guid track)
        {
            await using var scope = _services.CreateAsyncScope();
            var media = await scope.ServiceProvider.GetRequiredService<ITrackMediaResolver>().ResolveAudioAsync(track);
            await (await Cache.OpenAsync(media!, "medium", _deadline.Token)).Stream.DisposeAsync();
        }

        public Task SaveAsync(long? limit = null, bool favorites = false, List<string>? qualities = null) =>
            UseAsync(async service =>
            {
                await service.UpdateSettingsAsync(new UpdateAudioCacheSettingsRequest(limit, favorites, qualities ?? ["medium"]), default);
                return true;
            });

        public Task<AudioCacheStatusDto> StatusAsync() => UseAsync(service => service.GetStatusAsync(default));

        public async Task<T> UseAsync<T>(Func<AudioCacheService, Task<T>> use)
        {
            await using var scope = _services.CreateAsyncScope();
            return await use(scope.ServiceProvider.GetRequiredService<AudioCacheService>());
        }

        public async Task UntilAsync(Func<AudioCacheStatusDto, bool> done)
        {
            while (!done(await StatusAsync())) await Task.Delay(10, _deadline.Token);
        }

        public void Hold(string name) => File.WriteAllText(Path.Combine(_root, name + ".hold"), "");
        public void Release(string name) => File.Delete(Path.Combine(_root, name + ".hold"));
        public void Break(string name) => File.WriteAllText(Path.Combine(_root, name + ".broken"), "");
        public void Repair(string name) => File.Delete(Path.Combine(_root, name + ".broken"));
        public void Delete(string name) => File.Delete(Path.Combine(Music, name + ".wav"));

        public async ValueTask DisposeAsync()
        {
            await Worker.StopAsync(CancellationToken.None);
            await Cache.StopAsync(CancellationToken.None);
            await _services.DisposeAsync();
            Cache.Dispose();
            _deadline.Dispose();
            Directory.Delete(_root, recursive: true);
        }

        private sealed class Resolver(TrackMediaResolver inner, Host host) : ITrackMediaResolver
        {
            public Task<TrackAudioMedia?> ResolveAudioAsync(Guid trackId, CancellationToken cancellationToken = default) =>
                host.Offline && host._mode == Mode.Direct
                    ? throw new LibraryOfflineException()
                    : inner.ResolveAudioAsync(trackId, cancellationToken);
        }

        /// <summary>Anything but a local folder: only reachable through the interface, and sometimes down.</summary>
        private sealed class ObjectStore(LocalFileStorageService files, Host host) : IStorageService
        {
            private LocalFileStorageService Files => host.Offline ? throw new HttpRequestException("Connection refused") : files;
            public Task WriteObjectAsync(string objectPath, Stream source, long length, string contentType, CancellationToken cancellationToken = default) => throw new NotSupportedException();
            public Task<string> UploadFileAsync(Stream fileStream, string fileName, string contentType, string? folder = null) => throw new NotSupportedException();
            public async Task<StorageObjectMetadata?> GetObjectMetadataAsync(string filePath, CancellationToken cancellationToken = default)
            {
                if (host is { Offline: true, Silent: true }) await Task.Delay(Timeout.Infinite, cancellationToken);
                return await Files.GetObjectMetadataAsync(filePath, cancellationToken);
            }
            public Task CopyRangeToAsync(string filePath, long offset, long length, Stream destination, CancellationToken cancellationToken = default) => Files.CopyRangeToAsync(filePath, offset, length, destination, cancellationToken);
            public Task<bool> DeleteFileAsync(string filePath) => throw new NotSupportedException();
        }
    }
}
