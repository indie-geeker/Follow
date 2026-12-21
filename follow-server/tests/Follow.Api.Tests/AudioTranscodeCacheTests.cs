using System.Text;
using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

namespace Follow.Api.Tests;

public sealed class AudioTranscodeCacheTests
{
    [Fact]
    [Trait("Category", "Integration")]
    public async Task ConcurrentRequestsProduceSeekableM4aAndFileChangesInvalidateCache()
    {
        var root = Directory.CreateTempSubdirectory("follow-transcode-test-").FullName;
        var storageSettings = new StorageRuntimeSettings
        {
            Provider = StorageProviderKind.Local, LocalRoot = Path.Combine(root, "storage")
        };
        var storage = new LocalFileStorageService(storageSettings, NullLogger<LocalFileStorageService>.Instance);
        var cacheDir = Path.Combine(root, "cache");
        using var cache = new AudioTranscodeCache(Options.Create(new TranscodingOptions { CacheDirectory = cacheDir }),
            storageSettings, new LibraryRuntimeSettings(), storage, NullLogger<AudioTranscodeCache>.Instance);
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        try
        {
            var input = Path.Combine(root, "test.wav");
            WriteWave(input, 220);
            var trackId = Guid.NewGuid();
            TrackAudioMedia Media()
            {
                var info = new FileInfo(input);
                return new TrackAudioMedia(trackId, AudioStorageKind.ExternalLibrary, "audio/wav",
                    null, input, info.Length, $"{info.Length:x}-{info.LastWriteTimeUtc.Ticks:x}",
                    new TrackAudioFacts("pcm", "wav", true, 44100, 16, 1, 705, 1000, null));
            }

            await cache.StartAsync(deadline.Token);
            for (var attempt = 0; attempt < 100 && !cache.Available; attempt++)
                await Task.Delay(100, deadline.Token);
            Assert.True(cache.Available);
            Assert.False(cache.ShouldTranscode(Media(), "original"));
            Assert.False(cache.ShouldTranscode(Media() with
            {
                ContentType = "audio/mpeg", Facts = Media().Facts with { IsLossless = false, BitRateKbps = 128 }
            }, "medium"));

            var downloads = await Task.WhenAll(Enumerable.Range(0, 10)
                .Select(_ => cache.OpenAsync(Media(), "medium", deadline.Token)));
            string etag;
            try
            {
                etag = downloads[0].ETag;
                Assert.All(downloads, download => Assert.Equal(etag, download.ETag));
                Assert.Single(Directory.EnumerateFiles(cacheDir, "*.m4a"));
                var firstBytes = new byte[64];
                await downloads[0].Stream.ReadExactlyAsync(firstBytes, deadline.Token);
                Assert.Equal("ftyp", Encoding.ASCII.GetString(firstBytes, 4, 4));
                Assert.Contains("moov", Encoding.ASCII.GetString(firstBytes));
            }
            finally
            {
                foreach (var download in downloads) await download.Stream.DisposeAsync();
            }

            WriteWave(input, 330);
            File.SetLastWriteTimeUtc(input, DateTime.UtcNow.AddSeconds(5));
            var replacement = await cache.OpenAsync(Media(), "medium", deadline.Token);
            await using (replacement.Stream)
                Assert.NotEqual(etag, replacement.ETag);
            Assert.Empty(Directory.EnumerateFiles(cacheDir, "*.tmp"));
        }
        finally
        {
            await cache.StopAsync(CancellationToken.None);
            Directory.Delete(root, recursive: true);
        }
    }

    [Fact]
    public async Task DisconnectGracePeriod_ReusesInFlightTranscodeAndMaintenanceSurvivesErrors()
    {
        if (OperatingSystem.IsWindows()) return;

        var root = Directory.CreateTempSubdirectory("follow-transcode-grace-").FullName;
        var storageSettings = new StorageRuntimeSettings
        {
            Provider = StorageProviderKind.Local, LocalRoot = Path.Combine(root, "storage")
        };
        var storage = new LocalFileStorageService(storageSettings, NullLogger<LocalFileStorageService>.Instance);
        var cacheDir = Path.Combine(root, "cache");
        var invocationsPath = Path.Combine(root, "ffmpeg-calls.txt");
        var fakeFfmpeg = Path.Combine(root, "fake-ffmpeg.sh");
        await File.WriteAllTextAsync(fakeFfmpeg, $$"""
            #!/bin/sh
            set -eu
            if [ "${2:-}" = "-encoders" ]; then
              echo " A..... aac                  AAC (Advanced Audio Coding)"
              exit 0
            fi
            echo "run" >> "{{invocationsPath}}"
            sleep 0.4
            eval "out=\${$#}"
            printf 'FAKE_M4A_CONTENT' > "$out"
            """);
        File.SetUnixFileMode(fakeFfmpeg, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);

        using var cache = new AudioTranscodeCache(Options.Create(new TranscodingOptions
        {
            FfmpegExecutablePath = fakeFfmpeg,
            CacheDirectory = cacheDir,
            DisconnectGraceSeconds = 5,
            FfmpegThreads = 2
        }), storageSettings, new LibraryRuntimeSettings(), storage, NullLogger<AudioTranscodeCache>.Instance);
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        try
        {
            var input = Path.Combine(root, "test.wav");
            WriteWave(input, 220);
            var info = new FileInfo(input);
            var media = new TrackAudioMedia(Guid.NewGuid(), AudioStorageKind.ExternalLibrary, "audio/wav",
                null, input, info.Length, $"{info.Length:x}-{info.LastWriteTimeUtc.Ticks:x}",
                new TrackAudioFacts("pcm", "wav", true, 44100, 16, 1, 705, 1000, null));

            await cache.StartAsync(deadline.Token);
            for (var attempt = 0; attempt < 100 && !cache.Available; attempt++)
                await Task.Delay(50, deadline.Token);
            Assert.True(cache.Available);

            // First caller disconnects quickly (like a HEAD probe timeout or quick seek).
            using (var quickCancel = new CancellationTokenSource(TimeSpan.FromMilliseconds(100)))
            {
                await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
                    cache.OpenAsync(media, "medium", quickCancel.Token));
            }

            // Second caller connects shortly after and joins the SAME in-flight ffmpeg job.
            var audio = await cache.OpenAsync(media, "medium", deadline.Token);
            await using (audio.Stream)
            {
                var bytes = new byte[16];
                await audio.Stream.ReadExactlyAsync(bytes, deadline.Token);
                Assert.Equal("FAKE_M4A_CONTENT", Encoding.ASCII.GetString(bytes));
            }

            Assert.Single(await File.ReadAllLinesAsync(invocationsPath));

            // Maintenance pass runs without disabling availability.
            cache.RunMaintenancePass();
            Assert.True(cache.Available);
        }
        finally
        {
            await cache.StopAsync(CancellationToken.None);
            Directory.Delete(root, recursive: true);
        }
    }

    private static void WriteWave(string path, int frequency)
    {
        const int sampleRate = 44100;
        const int waveBytes = sampleRate * 2;
        using var stream = File.Create(path);
        using var writer = new BinaryWriter(stream);
        writer.Write("RIFF"u8);
        writer.Write(36 + waveBytes);
        writer.Write("WAVEfmt "u8);
        writer.Write(16);
        writer.Write((short)1);
        writer.Write((short)1);
        writer.Write(sampleRate);
        writer.Write(sampleRate * 2);
        writer.Write((short)2);
        writer.Write((short)16);
        writer.Write("data"u8);
        writer.Write(waveBytes);
        for (var sample = 0; sample < sampleRate; sample++)
            writer.Write((short)(Math.Sin(2 * Math.PI * frequency * sample / sampleRate) * 12000));
    }
}
