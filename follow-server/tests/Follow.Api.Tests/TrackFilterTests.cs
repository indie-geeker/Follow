using System.Runtime.CompilerServices;
using System.Security.Claims;
using System.Text.Json;
using Follow.Api.Endpoints;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Models;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Npgsql;

namespace Follow.Api.Tests;

public sealed class TrackFilterTests
{
    private static readonly Guid Alice = Guid.NewGuid();
    private static readonly Guid Bob = Guid.NewGuid();
    private static readonly Guid Pop = Guid.NewGuid();
    private static readonly Guid Rock = Guid.NewGuid();

    [Fact]
    public async Task Favorites_ContainOnlyTheRequestedUsersTracks()
    {
        await using var context = await SeedAsync(CreateInMemoryContext());

        Assert.Equal(["Cherry", "Apple"], await TitlesAsync(context, new() { FavoritedByUserId = Alice }));
        Assert.Equal(["Banana"], await TitlesAsync(context, new() { FavoritedByUserId = Bob }));
    }

    [Fact]
    public async Task Lossless_LeavesOutTracksOfUnknownQuality()
    {
        await using var context = await SeedAsync(CreateInMemoryContext());

        Assert.Equal(["Banana", "Apple"], await TitlesAsync(context, new() { LosslessOnly = true }));
    }

    [Fact]
    public async Task Tags_MatchAnyWithoutDuplicates_AndCombineWithOtherFilters()
    {
        await using var context = await SeedAsync(CreateInMemoryContext());

        // Apple carries both tags and must still be listed and counted once.
        Assert.Equal(["Banana", "Apple"], await TitlesAsync(context, new() { TagIds = [Pop, Rock, Pop] }));
        Assert.Equal(["Apple"], await TitlesAsync(context, new() { TagIds = [Pop] }));
        Assert.Equal(["Apple"], await TitlesAsync(context, new()
        {
            FavoritedByUserId = Alice,
            LosslessOnly = true,
            TagIds = [Pop, Rock]
        }));
    }

    [Fact]
    public async Task Sort_OrdersByTitleOrArtist_WithUnknownArtistsLast()
    {
        await using var context = await SeedAsync(CreateInMemoryContext());

        Assert.Equal(["Cherry", "Banana", "Apple"], await TitlesAsync(context, new()));
        Assert.Equal(["Cherry", "Banana", "Apple"], await TitlesAsync(context, new() { Sort = TrackSort.Recent }));
        Assert.Equal(["Apple", "Banana", "Cherry"], await TitlesAsync(context, new() { Sort = TrackSort.Title }));
        Assert.Equal(["Banana", "Apple", "Cherry"], await TitlesAsync(context, new() { Sort = TrackSort.Artist }));
    }

    [Fact]
    public async Task FilteredPages_ReportTheFilteredTotal()
    {
        await using var context = await SeedAsync(CreateInMemoryContext());

        var (tracks, total) = await ServiceFactory.CreateTrackService(context)
            .GetTracksAsync(new() { Page = 2, PageSize = 1, LosslessOnly = true });

        Assert.Equal("Apple", Assert.Single(tracks).Title);
        Assert.Equal(2, total);
    }

    [Fact]
    public async Task TooManyTagsAndUnknownSorts_AreRejected()
    {
        await using var context = CreateInMemoryContext();
        var tagIds = Enumerable.Range(0, TrackQuery.MaximumTagIds + 1).Select(_ => Guid.NewGuid()).ToArray();

        await Assert.ThrowsAsync<DomainValidationException>(() =>
            ServiceFactory.CreateTrackService(context).GetTracksAsync(new() { TagIds = tagIds }));
        Assert.Throws<DomainValidationException>(() => TrackQuery.ParseSort("random"));
        Assert.Null(TrackQuery.ParseSort(null));
        Assert.Equal(TrackSort.Title, TrackQuery.ParseSort("Title"));
    }

    [Fact]
    public async Task Endpoint_BindsRepeatedTagsAndTakesTheUserFromTheToken()
    {
        await using var context = await SeedAsync(CreateInMemoryContext());

        var (status, titles) = await RequestAsync(
            context, Alice, $"?favorite=true&lossless=true&tagIds={Pop}&tagIds={Rock}&sort=title&userId={Bob}");
        Assert.Equal(StatusCodes.Status200OK, status);
        Assert.Equal(["Apple"], titles);

        (_, titles) = await RequestAsync(context, Alice, $"?tagIds={Pop}&tagIds={Rock}&sort=title");
        Assert.Equal(["Apple", "Banana"], titles);

        (_, titles) = await RequestAsync(context, Alice, "");
        Assert.Equal(["Cherry", "Banana", "Apple"], titles);

        (status, _) = await RequestAsync(context, null, "?favorite=true");
        Assert.Equal(StatusCodes.Status401Unauthorized, status);
    }

    [Fact]
    public async Task PostgreSql_TranslatesEveryFilterAndSort()
    {
        await WithDisposableDatabaseAsync(async connectionString =>
        {
            await using var context = new FollowDbContext(
                new DbContextOptionsBuilder<FollowDbContext>().UseNpgsql(connectionString).Options);
            await context.Database.MigrateAsync();
            await SeedAsync(context);

            Assert.Equal(["Apple"], await TitlesAsync(context, new()
            {
                FavoritedByUserId = Alice,
                LosslessOnly = true,
                TagIds = [Pop, Rock],
                Sort = TrackSort.Title
            }));
            Assert.Equal(["Banana", "Apple"], await TitlesAsync(context, new() { TagIds = [Pop, Rock] }));
            Assert.Equal(["Apple", "Banana", "Cherry"], await TitlesAsync(context, new() { Sort = TrackSort.Title }));
            Assert.Equal(["Banana", "Apple", "Cherry"], await TitlesAsync(context, new() { Sort = TrackSort.Artist }));
        });
    }

    [Fact]
    public async Task PostgreSql_SortsTracksArtistsAndAlbumsByPinyin()
    {
        string[] unordered = ["晴天", "banana", "安静", "夜曲", "Apple", "稻香"];
        string[] expected = ["安静", "稻香", "晴天", "夜曲", "Apple", "banana"];

        await WithDisposableDatabaseAsync(async connectionString =>
        {
            await using var context = new FollowDbContext(
                new DbContextOptionsBuilder<FollowDbContext>().UseNpgsql(connectionString).Options);
            await context.Database.MigrateAsync();
            foreach (var name in unordered)
            {
                var artist = new Artist { Name = name };
                context.Albums.Add(new Album { Title = name, Artist = artist });
                context.Tracks.Add(CreateTrack(name, DateTime.UtcNow, lossless: null, artist));
            }
            await context.SaveChangesAsync();
            context.ChangeTracker.Clear();

            var queue = new StorageDeletionQueue(context);
            var artists = await new ArtistService(context, null!, queue, NullLogger<ArtistService>.Instance)
                .GetArtistsAsync();
            var albums = await new AlbumService(context, null!, queue, NullLogger<AlbumService>.Instance)
                .GetAlbumsAsync();

            Assert.Equal(expected, await TitlesAsync(context, new() { Sort = TrackSort.Title }));
            Assert.Equal(expected, await TitlesAsync(context, new() { Sort = TrackSort.Artist }));
            Assert.Equal(expected, artists.Select(artist => artist.Name));
            Assert.Equal(expected, albums.Select(album => album.Title));
        });
    }

    private static async Task<string[]> TitlesAsync(FollowDbContext context, TrackQuery query)
    {
        var (tracks, total) = await ServiceFactory.CreateTrackService(context).GetTracksAsync(query);
        Assert.Equal(tracks.Count, total);
        return [.. tracks.Select(track => track.Title)];
    }

    private static async Task<(int Status, string[] Titles)> RequestAsync(
        FollowDbContext database, Guid? userId, string queryString)
    {
        var builder = WebApplication.CreateBuilder();
        builder.Services.AddAuthorization();
        builder.Services.AddSingleton<ITrackService>(ServiceFactory.CreateTrackService(database));
        builder.Services.AddSingleton<ITrackMediaResolver>(_ => null!);
        builder.Services.AddSingleton<IMusicImportService>(_ => null!);
        builder.Services.AddSingleton<IStorageService>(_ => null!);
        builder.Services.AddSingleton(new MusicImportRuntimeSettings());
        builder.Services.AddSingleton(new AudioFingerprintCapabilityState());
        builder.Services.AddSingleton(_ =>
            (AudioTranscodeCache)RuntimeHelpers.GetUninitializedObject(typeof(AudioTranscodeCache)));
        await using var app = builder.Build();
        app.MapTrackEndpoints();
        var endpoint = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .OfType<RouteEndpoint>()
            .Single(candidate => candidate.Metadata.GetMetadata<IEndpointNameMetadata>()?.EndpointName == "GetTracks");

        var http = new DefaultHttpContext { RequestServices = app.Services };
        http.Request.Method = HttpMethods.Get;
        http.Request.QueryString = new QueryString(queryString);
        if (userId is { } id)
            http.User = new ClaimsPrincipal(new ClaimsIdentity(
                [new Claim(ClaimTypes.NameIdentifier, id.ToString())], "test"));
        using var body = new MemoryStream();
        http.Response.Body = body;
        await endpoint.RequestDelegate!(http);

        if (http.Response.StatusCode != StatusCodes.Status200OK) return (http.Response.StatusCode, []);
        body.Position = 0;
        using var json = await JsonDocument.ParseAsync(body);
        return (http.Response.StatusCode,
            [.. json.RootElement.GetProperty("tracks").EnumerateArray()
                .Select(track => track.GetProperty("title").GetString()!)]);
    }

    /// <summary>Newest first the visible tracks are Cherry, Banana, Apple.</summary>
    private static async Task<FollowDbContext> SeedAsync(FollowDbContext context)
    {
        var start = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
        var apple = CreateTrack("Apple", start, lossless: true, new Artist { Name = "Zoe" });
        var banana = CreateTrack("Banana", start.AddDays(1), lossless: true, new Artist { Name = "Amy" });
        var cherry = CreateTrack("Cherry", start.AddDays(2), lossless: null, artist: null);
        var missing = CreateTrack("Missing", start.AddDays(3), lossless: true, artist: null);
        missing.MissingSince = start.AddDays(4);

        context.Users.AddRange(CreateUser(Alice, "alice"), CreateUser(Bob, "bob"));
        context.Tags.AddRange(new Tag { Id = Pop, Name = "Pop" }, new Tag { Id = Rock, Name = "Rock" });
        context.Tracks.AddRange(apple, banana, cherry, missing);
        context.Favorites.AddRange(
            new Favorite { UserId = Alice, TrackId = apple.Id },
            new Favorite { UserId = Alice, TrackId = cherry.Id },
            new Favorite { UserId = Alice, TrackId = missing.Id },
            new Favorite { UserId = Bob, TrackId = banana.Id });
        context.TrackTags.AddRange(
            new TrackTag { TrackId = apple.Id, TagId = Pop },
            new TrackTag { TrackId = apple.Id, TagId = Rock },
            new TrackTag { TrackId = banana.Id, TagId = Rock },
            new TrackTag { TrackId = missing.Id, TagId = Pop });
        await context.SaveChangesAsync();
        context.ChangeTracker.Clear();
        return context;
    }

    private static Track CreateTrack(string title, DateTime createdAt, bool? lossless, Artist? artist) => new()
    {
        Id = Guid.NewGuid(),
        Title = title,
        FilePath = $"tracks/{title}",
        CreatedAt = createdAt,
        IsLossless = lossless,
        Artist = artist
    };

    private static User CreateUser(Guid id, string name) => new()
    {
        Id = id,
        Username = name,
        Email = $"{name}@example.test",
        PasswordHash = "hash"
    };

    private static FollowDbContext CreateInMemoryContext() => new(
        new DbContextOptionsBuilder<FollowDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options);

    private static async Task WithDisposableDatabaseAsync(Func<string, Task> test)
    {
        var adminConnectionString = Environment.GetEnvironmentVariable("FOLLOW_TEST_POSTGRES");
        if (string.IsNullOrWhiteSpace(adminConnectionString))
            throw new InvalidOperationException("FOLLOW_TEST_POSTGRES is required for track filter translation tests.");

        var databaseName = $"follow_track_filter_{Guid.NewGuid():N}";
        await using var admin = new NpgsqlConnection(adminConnectionString);
        await admin.OpenAsync();
        await using (var create = new NpgsqlCommand($"CREATE DATABASE \"{databaseName}\"", admin))
            await create.ExecuteNonQueryAsync();
        try
        {
            await test(new NpgsqlConnectionStringBuilder(adminConnectionString)
            {
                Database = databaseName,
                Pooling = false
            }.ConnectionString);
        }
        finally
        {
            await using var drop = new NpgsqlCommand($"DROP DATABASE \"{databaseName}\" WITH (FORCE)", admin);
            await drop.ExecuteNonQueryAsync();
        }
    }
}
