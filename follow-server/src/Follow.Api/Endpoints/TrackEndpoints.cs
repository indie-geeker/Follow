using System.Security.Claims;
using Follow.Api.RateLimiting;
using Follow.Api.Media;
using Follow.Api.Uploads;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Models;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Follow.Shared.DTOs;

namespace Follow.Api.Endpoints;

public static class TrackEndpoints
{
    public static void MapTrackEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/tracks").WithTags("Tracks");

        // Public endpoints (authenticated users)
        group.MapGet("/", GetTracks)
            .WithName("GetTracks")
            .WithDescription("Get tracks with pagination, filters and sorting")
            .RequireAuthorization();

        group.MapGet("/{id:guid}", GetTrackById)
            .WithName("GetTrackById")
            .WithDescription("Get a track by ID")
            .RequireAuthorization();

        group.MapPost("/batch-lookup", BatchLookupTracks)
            .WithName("BatchLookupTracks")
            .WithDescription("Batch lookup tracks by IDs (up to 100)")
            .RequireAuthorization();

        group.MapPost("/prepare", PrepareTracks)
            .WithName("PrepareTracks")
            .WithDescription("Convert the tracks that play next ahead of time (up to 3)")
            .RequireAuthorization();

        group.MapMethods("/{id:guid}/stream", [HttpMethods.Get, HttpMethods.Head], StreamTrack)
            .WithName("StreamTrack")
            .WithDescription("Stream audio for playback")
            .RequireAuthorization()
            .RequireRateLimiting(RateLimitPolicies.Stream)
            .WithMetadata(ExemptFromGlobalApiRateLimitMetadata.ReadOnlyMedia);

        // Admin endpoints
        group.MapPost("/upload", UploadTrack)
            .WithName("UploadTrack")
            .WithDescription("Upload a new track (Admin only)")
            .RequireAuthorization(Policies.AdminOnly)
            .RequireRateLimiting(RateLimitPolicies.Upload)
            .WithMaxRequestBodySize(UploadLimitConfiguration.MaxRequestBodyBytes)
            .AddEndpointFilter(async (invocationContext, next) =>
            {
                var library = invocationContext.HttpContext.RequestServices.GetService<LibraryRuntimeSettings>();
                if (library?.IsDirectMode == true)
                {
                    return Results.Conflict(ApiResponse.Error(
                        409,
                        "当前为直读音乐目录模式，不支持通过网页上传音频文件；请直接将音频放入只读音乐目录并执行同步。"));
                }
                return await next(invocationContext);
            })
            .DisableAntiforgery();

        group.MapPost("/{id:guid}/cover", UploadCover)
            .WithName("UploadTrackCover")
            .WithDescription("Upload cover image for a track (Admin only)")
            .RequireAuthorization(Policies.AdminOnly)
            .RequireRateLimiting(RateLimitPolicies.Upload)
            .WithMaxRequestBodySize(UploadLimitConfiguration.CoverUploadRequestBodyBytes)
            .DisableAntiforgery();

        group.MapPost("/{id:guid}/lyrics", UploadLyrics)
            .WithName("UploadTrackLyrics")
            .WithDescription("Upload lyrics file for a track (Admin only)")
            .RequireAuthorization(Policies.AdminOnly)
            .RequireRateLimiting(RateLimitPolicies.Upload)
            .DisableAntiforgery();

        group.MapGet("/{id:guid}/lyrics", GetLyrics)
            .WithName("GetTrackLyrics")
            .WithDescription("Get lyrics for a track")
            .RequireAuthorization();

        group.MapPut("/{id:guid}", UpdateTrack)
            .WithName("UpdateTrack")
            .WithDescription("Update track metadata (Admin only)")
            .RequireAuthorization(Policies.AdminOnly);

        group.MapPost("/{id:guid}/unlock-metadata", UnlockTrackMetadata)
            .WithName("UnlockTrackMetadata")
            .WithDescription("Unlock manual metadata override lock on a direct-library track (Admin only)")
            .RequireAuthorization(Policies.AdminOnly);

        group.MapDelete("/{id:guid}", DeleteTrack)
            .WithName("DeleteTrack")
            .WithDescription("Delete a track (Admin only)")
            .RequireAuthorization(Policies.AdminOnly);

        // Tag endpoints
        group.MapGet("/{id:guid}/tags", GetTrackTags)
            .WithName("GetTrackTags")
            .WithDescription("Get all tags for a track")
            .RequireAuthorization();

        group.MapPut("/{id:guid}/tags", SetTrackTags)
            .WithName("SetTrackTags")
            .WithDescription("Set tags for a track (Admin only)")
            .RequireAuthorization(Policies.AdminOnly);

        // Cover image endpoint
        group.MapMethods("/cover/{*path}", [HttpMethods.Get, HttpMethods.Head], GetCoverImage)
            .WithName("GetCoverImage")
            .WithDescription("Get cover image by path")
            .AllowAnonymous()
            .RequireRateLimiting(RateLimitPolicies.Cover)
            .WithMetadata(ExemptFromGlobalApiRateLimitMetadata.ReadOnlyMedia);
    }

    private static async Task<IResult> GetTracks(
        ClaimsPrincipal principal,
        ITrackService trackService,
        int page = 1,
        int pageSize = 20,
        string? search = null,
        Guid? artistId = null,
        Guid? albumId = null,
        bool includeMissing = false,
        bool onlyMissing = false,
        bool favorite = false,
        bool lossless = false,
        Guid[]? tagIds = null,
        string? sort = null,
        CancellationToken cancellationToken = default)
    {
        Guid? favoritedByUserId = null;
        if (favorite)
        {
            // Favorites are personal, so the user always comes from the token.
            if (!Guid.TryParse(principal.FindFirst(ClaimTypes.NameIdentifier)?.Value, out var userId))
                return Results.Unauthorized();
            favoritedByUserId = userId;
        }

        var isAdmin = principal.IsInRole(Roles.Admin);
        var filterOnlyMissing = onlyMissing && isAdmin;
        var allowMissing = (includeMissing || onlyMissing) && isAdmin;
        var (tracks, totalCount) = await trackService.GetTracksAsync(
            new TrackQuery
            {
                Page = page,
                PageSize = pageSize,
                Search = search,
                ArtistId = artistId,
                AlbumId = albumId,
                IncludeMissing = allowMissing,
                OnlyMissing = filterOnlyMissing,
                FavoritedByUserId = favoritedByUserId,
                LosslessOnly = lossless,
                TagIds = tagIds ?? [],
                Sort = TrackQuery.ParseSort(sort)
            },
            cancellationToken);
        return Results.Ok(new
        {
            tracks,
            totalCount,
            page,
            pageSize,
            totalPages = (int)Math.Ceiling((double)totalCount / pageSize)
        });
    }

    private static async Task<IResult> BatchLookupTracks(
        BatchTrackLookupRequest request,
        ITrackService trackService,
        CancellationToken cancellationToken)
    {
        if (request.Ids == null)
            return Results.BadRequest(ApiResponse.Error(400, "ids 不能为空"));
        var tracks = await trackService.GetTracksByIdsAsync(request.Ids, cancellationToken);
        return Results.Ok(tracks);
    }

    private static async Task<IResult> UnlockTrackMetadata(
        Guid id,
        ITrackService trackService,
        CancellationToken cancellationToken)
    {
        var unlocked = await trackService.UnlockTrackMetadataAsync(id, cancellationToken);
        return unlocked ? Results.NoContent() : Results.NotFound();
    }

    private static async Task<IResult> GetTrackById(
        Guid id, ITrackService trackService, ITrackMediaResolver mediaResolver, CancellationToken cancellationToken)
    {
        var track = await trackService.GetTrackByIdAsync(id);
        if (track is { ExternalLyrics: true, MissingSince: null })
        {
            try
            {
                if (await mediaResolver.ResolveAudioAsync(id, cancellationToken) is { } media)
                    track = track with { AudioVersion = media.AudioVersion };
            }
            catch (LibraryOfflineException)
            {
                // Indexed details stay readable while the music drive is offline.
            }
        }
        return track == null ? Results.NotFound() : Results.Ok(track);
    }

    private static async Task<IResult> PrepareTracks(
        PrepareTracksRequest request,
        ClaimsPrincipal principal,
        ITrackMediaResolver mediaResolver,
        [Microsoft.AspNetCore.Mvc.FromServices] AudioTranscodeCache transcoding,
        HttpContext context,
        CancellationToken cancellationToken)
    {
        if (request.Ids == null || request.Ids.Count > AudioTranscodeCache.MaxPreparedTracks)
            return Results.BadRequest(ApiResponse.Error(
                400, $"ids 不能为空，且最多 {AudioTranscodeCache.MaxPreparedTracks} 首"));
        if (request.Quality == null || !AudioTranscodeCache.Profiles.ContainsKey(request.Quality))
            return Results.BadRequest(new { error = "Unknown audio quality profile." });
        if (principal.FindFirst(ClaimTypes.NameIdentifier)?.Value is not { Length: > 0 } userId)
            return Results.Unauthorized();

        var upcoming = new List<TrackAudioMedia>();
        try
        {
            foreach (var id in request.Ids.Distinct())
                if (await mediaResolver.ResolveAudioAsync(id, cancellationToken) is { } media)
                    upcoming.Add(media);
        }
        catch (LibraryOfflineException ex)
        {
            return LibraryOffline(context, ex);
        }

        transcoding.Prepare(userId, upcoming, request.Quality);
        return Results.Accepted();
    }

    private static IResult LibraryOffline(HttpContext context, LibraryOfflineException ex)
    {
        // The header lets clients recognize this from HEAD probes, which carry no body.
        context.Response.Headers["X-Follow-Error"] = LibraryOfflineException.ErrorCode;
        context.Response.Headers.CacheControl = "no-store";
        return Results.Json(
            new { code = 503, message = ex.Message, errorCode = LibraryOfflineException.ErrorCode },
            statusCode: StatusCodes.Status503ServiceUnavailable);
    }

    private static async Task<IResult> StreamTrack(
        Guid id,
        ITrackMediaResolver mediaResolver,
        IStorageService storageService,
        [Microsoft.AspNetCore.Mvc.FromServices] AudioTranscodeCache transcoding,
        HttpContext context,
        CancellationToken cancellationToken,
        string quality = "original",
        string? expectedContentType = null,
        string? expectedAudioVersion = null)
    {
        if (quality != "original" && !AudioTranscodeCache.Profiles.ContainsKey(quality))
            return Results.BadRequest(new { error = "Unknown audio quality profile." });

        TrackAudioMedia? media;
        try
        {
            media = await mediaResolver.ResolveAudioAsync(id, cancellationToken);
        }
        catch (LibraryOfflineException ex)
        {
            return LibraryOffline(context, ex);
        }
        if (media == null)
            return Results.NotFound();

        if (expectedAudioVersion != null && expectedAudioVersion != media.AudioVersion)
            return Results.Conflict(new { error = "音频版本已更新，请刷新曲目信息后重试下载。" });

        var convert = transcoding.ShouldTranscode(media, quality);
        var actualType = convert ? "audio/mp4" : media.ContentType;
        if (expectedContentType != null && expectedContentType != actualType)
            return Results.Conflict(new { error = "Audio representation changed. Retry the download." });

        context.Response.Headers["X-Follow-Audio-Profile"] = convert ? quality : "original";
        context.Response.Headers["X-Follow-Transcoded"] = convert ? "true" : "false";
        if (convert)
        {
            if (HttpMethods.IsHead(context.Request.Method))
            {
                try
                {
                    var cached = await transcoding.TryOpenCachedAsync(media, quality, cancellationToken);
                    context.Response.Headers.CacheControl = "private, no-cache";
                    context.Response.Headers.XContentTypeOptions = "nosniff";
                    if (cached != null)
                    {
                        return Results.File(cached.Stream, "audio/mp4", enableRangeProcessing: true,
                            entityTag: new Microsoft.Net.Http.Headers.EntityTagHeaderValue($"\"{cached.ETag}\""));
                    }
                    context.Response.ContentType = "audio/mp4";
                    return Results.StatusCode(StatusCodes.Status200OK);
                }
                catch (FileNotFoundException)
                {
                    return Results.NotFound();
                }
            }
            try
            {
                var file = await transcoding.OpenAsync(media, quality, cancellationToken);
                context.Response.Headers.CacheControl = "private, no-cache";
                context.Response.Headers.XContentTypeOptions = "nosniff";
                return Results.File(file.Stream, "audio/mp4", enableRangeProcessing: true,
                    entityTag: new Microsoft.Net.Http.Headers.EntityTagHeaderValue($"\"{file.ETag}\""));
            }
            catch (FileNotFoundException)
            {
                return Results.NotFound();
            }
            catch (Exception ex) when (!cancellationToken.IsCancellationRequested &&
                ex is IOException or OperationCanceledException or System.ComponentModel.Win32Exception)
            {
                context.Response.Headers.Remove("X-Follow-Audio-Profile");
                context.Response.Headers.Remove("X-Follow-Transcoded");
                context.Response.Headers.RetryAfter = "5";
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }
        }

        if (media.StorageKind == AudioStorageKind.ExternalLibrary &&
            !string.IsNullOrWhiteSpace(media.FullFilePath))
        {
            return new LocalFileStreamResult(
                media.FullFilePath,
                media.ContentType,
                media.ETag);
        }

        if (string.IsNullOrWhiteSpace(media.ManagedObjectPath))
            return Results.NotFound();

        return new StorageObjectResult(
            storageService,
            media.ManagedObjectPath,
            media.ContentType);
    }

    public static async Task<IResult> UploadTrack(
        IFormFile file,
        string? clientRequestId,
        ClaimsPrincipal principal,
        IMusicImportService importService,
        MusicImportRuntimeSettings settings,
        AudioFingerprintCapabilityState fingerprintCapability,
        CancellationToken cancellationToken,
        [Microsoft.AspNetCore.Mvc.FromServices] LibraryRuntimeSettings? librarySettings = null)
    {
        if (librarySettings?.IsDirectMode == true)
        {
            return Results.Conflict(ApiResponse.Error(
                409,
                "当前为直读音乐目录模式，不支持通过网页上传音频文件；请直接将音频放入只读音乐目录并执行同步。"));
        }
        if (!fingerprintCapability.CanIngest(settings.IngestionEnabled))
        {
            return Results.Json(
                new
                {
                    code = fingerprintCapability.Current.ErrorCode ?? "FINGERPRINT_UNAVAILABLE",
                    message = "Acoustic fingerprint analysis is unavailable; upload was not accepted."
                },
                statusCode: StatusCodes.Status503ServiceUnavailable);
        }
        if (!Guid.TryParse(
                principal.FindFirstValue(ClaimTypes.NameIdentifier),
                out var userId))
        {
            return Results.Unauthorized();
        }
        if (file.Length == 0)
            return Results.BadRequest(new { error = "No file uploaded" });

        if (!Follow.Core.Services.AudioFilePolicy.TryGetCanonicalContentType(file.FileName, out _))
            return Results.BadRequest(new { error = "Unsupported audio format" });

        await using var stream = file.OpenReadStream();
        var accepted = await importService.CreateBrowserUploadAsync(
            userId,
            new BrowserMusicImportUpload(
                stream,
                file.FileName,
                file.ContentType,
                file.Length,
                string.IsNullOrWhiteSpace(clientRequestId)
                    ? Guid.NewGuid().ToString("N")
                    : clientRequestId),
            cancellationToken);
        return Results.Accepted(
            $"/api/admin/music-imports/{accepted.BatchId}",
            accepted);
    }

    private static async Task<IResult> UpdateTrack(
        Guid id,
        UpdateTrackRequest request,
        ITrackService trackService)
    {
        var track = await trackService.UpdateTrackAsync(id, request);
        return track == null ? Results.NotFound() : Results.Ok(track);
    }

    private static async Task<IResult> DeleteTrack(Guid id, ITrackService trackService)
    {
        try
        {
            var success = await trackService.DeleteTrackAsync(id);
            return success ? Results.NoContent() : Results.NotFound();
        }
        catch (DomainConflictException exception)
        {
            return Results.Conflict(ApiResponse.Error(409, exception.Message));
        }
    }

    private static Task<IResult> UploadCover(
        Guid id,
        IFormFile file,
        ITrackService trackService,
        CancellationToken cancellationToken) =>
        CoverUploadHelper.HandleUploadAsync(
            file,
            (stream, fileName, contentType) =>
                trackService.UploadTrackCoverAsync(id, stream, fileName, contentType),
            cancellationToken);

    private static async Task<IResult> UploadLyrics(
        Guid id,
        IFormFile file,
        ITrackService trackService)
    {
        if (file.Length == 0)
            return Results.BadRequest(new { error = "No file uploaded" });

        if (file.Length > CoverUploadHelper.MaxLyricsBytes)
            return Results.BadRequest(new { error = "Lyrics file exceeds maximum size of 1 MB." });

        var allowedExtensions = new[] { ".lrc", ".txt" };
        var extension = Path.GetExtension(file.FileName).ToLowerInvariant();
        
        if (!allowedExtensions.Contains(extension))
            return Results.BadRequest(new { error = "Unsupported lyrics format. Use LRC or TXT." });

        try
        {
            await using var stream = file.OpenReadStream();
            var lyricsUrl = await trackService.UploadTrackLyricsAsync(id, stream, file.FileName, file.ContentType);
            return Results.Ok(new { lyricsUrl });
        }
        catch (DomainNotFoundException ex)
        {
            return Results.NotFound(new { error = ex.Message });
        }
    }

    private static async Task<IResult> GetLyrics(
        Guid id,
        [Microsoft.AspNetCore.Mvc.FromServices] TrackLyricsService lyricsService,
        IStorageService storageService,
        HttpContext context,
        CancellationToken cancellationToken)
    {
        var (track, sidecar) = await lyricsService.ResolveAsync(id, cancellationToken);
        if (sidecar != null)
        {
            context.Response.Headers.CacheControl = "private, no-cache";
            context.Response.Headers["X-Follow-Lyrics-Format"] = sidecar.IsSynced ? "synced" : "plain";
            var bytes = System.Text.Encoding.UTF8.GetBytes(sidecar.Content);
            var hash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes));
            return Results.File(bytes, "text/plain; charset=utf-8",
                entityTag: new Microsoft.Net.Http.Headers.EntityTagHeaderValue($"\"{hash}\""));
        }
        if (track?.LyricsUrl == null)
        {
            if (track?.LyricsInstrumental == true)
                context.Response.Headers["X-Follow-Lyrics-Format"] = "instrumental";
            return track?.AudioStorageKind == AudioStorageKind.ExternalLibrary || track?.LyricsInstrumental == true
                ? Results.NoContent() : Results.NotFound();
        }
        if (track.LyricsFormat != null)
            context.Response.Headers["X-Follow-Lyrics-Format"] = track.LyricsFormat;
        return new StorageObjectResult(storageService, track.LyricsUrl, "text/plain; charset=utf-8",
            cacheControl: "private, no-cache");
    }

    private static async Task<IResult> GetTrackTags(Guid id, ITrackService trackService)
    {
        var tags = await trackService.GetTrackTagsAsync(id);
        return Results.Ok(tags);
    }

    private static async Task<IResult> SetTrackTags(
        Guid id,
        SetTrackTagsRequest request,
        ITrackService trackService)
    {
        if (request.TagIds == null)
            return Results.BadRequest(ApiResponse.Error(400, "tagIds 不能为空"));

        var success = await trackService.SetTrackTagsAsync(id, request.TagIds);
        return success ? Results.Ok() : Results.NotFound();
    }

    private static async Task<IResult> GetCoverImage(
        string path,
        IStorageService storageService)
    {
        if (!MediaPathPolicy.AllowsAnonymousCover(path))
            return Results.NotFound();

        var contentType = Path.GetExtension(path).ToLowerInvariant() switch
        {
            ".jpg" or ".jpeg" => "image/jpeg",
            ".png" => "image/png",
            ".webp" => "image/webp",
            ".gif" => "image/gif",
            _ => "application/octet-stream"
        };
        
        return new StorageObjectResult(
            storageService,
            path,
            contentType,
            cacheControl: "public, max-age=86400");
    }
}

public record SetTrackTagsRequest(List<Guid>? TagIds);
