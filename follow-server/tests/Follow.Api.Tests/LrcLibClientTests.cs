using System.Net;
using System.Net.Http.Json;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Follow.Api.Tests;

public sealed class LrcLibClientTests
{
    [Fact]
    public async Task Match_ReturnsCompatibleRecordingWhenExactLookupMisses()
    {
        var requests = new List<Uri>();
        using var client = Create(uri =>
        {
            requests.Add(uri);
            if (uri.AbsolutePath == "/api/get")
                return new HttpResponseMessage(HttpStatusCode.NotFound);
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = JsonContent.Create(new LrcLibCandidate[]
                {
                    new(1, "Fixture", "Artist", "Concert", 215, false, "[00:01]live", null),
                    new(2, "Fixture", "Different artist", "Album", 180, false, "[00:01]cover", null),
                    new(3, "Fixture", "Artist", "Album", 179.5, false, "[00:01]studio", null)
                })
            };
        });
        var result = await client.MatchAsync("Fixture", "Artist", "Album", 180000, default);
        Assert.Equal(3, result?.Id);
        Assert.Equal(2, requests.Count);
        Assert.Contains("duration=180", requests[0].Query);
        Assert.Equal("/api/search", requests[1].AbsolutePath);
    }

    [Fact]
    public async Task RateLimit_DoesNotSendAnotherRequestDuringRetryWindow()
    {
        var calls = 0;
        using var client = Create(_ =>
        {
            calls++;
            var response = new HttpResponseMessage(HttpStatusCode.TooManyRequests);
            response.Headers.RetryAfter = new System.Net.Http.Headers.RetryConditionHeaderValue(TimeSpan.FromMinutes(1));
            return response;
        });
        await Assert.ThrowsAsync<DomainConflictException>(() => client.GetAsync(3, default));
        await Assert.ThrowsAsync<DomainConflictException>(() => client.SearchAsync("Fixture", "Artist", default));
        Assert.Equal(1, calls);
    }

    [Fact]
    public async Task Backfill_AdvancesPastPoisonPillTrackAndMatchesNextTrack()
    {
        var dbOptions = new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase($"lrclib-poison-{Guid.NewGuid():N}")
            .Options;
        await using var db = new FollowDbContext(dbOptions);
        var artist = new Artist { Id = Guid.NewGuid(), Name = "Artist" };
        var poisonId = Guid.Parse("00000000-0000-0000-0000-000000000001");
        var healthyId = Guid.Parse("00000000-0000-0000-0000-000000000002");
        db.Artists.Add(artist);
        db.Tracks.AddRange(
            new Track { Id = poisonId, Title = "Poison", ArtistId = artist.Id, DurationSeconds = 180, FilePath = "tracks/a.flac" },
            new Track { Id = healthyId, Title = "Healthy", ArtistId = artist.Id, DurationSeconds = 180, FilePath = "tracks/b.flac" });
        await db.SaveChangesAsync();

        var lrcOptions = Options.Create(new LrcLibOptions { Enabled = true, BackfillDelayMilliseconds = 0 });
        using var client = new LrcLibClient(new HttpClient(new Handler(uri =>
        {
            if (uri.Query.Contains("Poison", StringComparison.Ordinal))
                return new HttpResponseMessage(HttpStatusCode.InternalServerError);
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = JsonContent.Create(new LrcLibCandidate(9, "Healthy", "Artist", null, 180, false, "[00:01]ok", null))
            };
        })) { BaseAddress = new Uri("https://lyrics.example.test/") }, lrcOptions);

        var tempRoot = Directory.CreateTempSubdirectory("follow-lrclib-test-").FullName;
        try
        {
            var storage = new LocalFileStorageService(
                new StorageRuntimeSettings { Provider = StorageProviderKind.Local, LocalRoot = tempRoot },
                Microsoft.Extensions.Logging.Abstractions.NullLogger<LocalFileStorageService>.Instance);
            var service = new TrackLyricsService(db, storage, new StorageDeletionQueue(db), new LibraryRuntimeSettings(),
                client, lrcOptions, new LyricsBackfillGate());

            var matched = await service.BackfillAsync(10, default);
            Assert.Equal(1, matched);

            var poisonTrack = await db.Tracks.FindAsync(poisonId);
            var healthyTrack = await db.Tracks.FindAsync(healthyId);
            Assert.NotNull(poisonTrack!.LyricsLastAttemptedAt);
            Assert.Null(poisonTrack.LyricsUrl);
            Assert.NotNull(healthyTrack!.LyricsUrl);
            Assert.Equal("lrclib", healthyTrack.LyricsSource);
        }
        finally
        {
            if (Directory.Exists(tempRoot)) Directory.Delete(tempRoot, recursive: true);
        }
    }

    private static LrcLibClient Create(Func<Uri, HttpResponseMessage> respond) =>
        new(new HttpClient(new Handler(respond)) { BaseAddress = new Uri("https://lyrics.example.test/") },
            Options.Create(new LrcLibOptions { Enabled = true }));

    private sealed class Handler(Func<Uri, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(respond(request.RequestUri!));
    }
}
