using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Follow.Shared.DTOs;
using Microsoft.AspNetCore.Mvc;

namespace Follow.Api.Endpoints;

public static class AudioCacheEndpoints
{
    public static void MapAudioCacheEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/admin/audio-cache")
            .WithTags("Audio Cache")
            .RequireAuthorization(Policies.AdminOnly);

        group.MapGet("/", async ([FromServices] AudioCacheService service, CancellationToken token) =>
                Results.Ok(await service.GetStatusAsync(token)))
            .WithName("GetAudioCache")
            .WithDescription("Get the size, settings, and pre-caching progress of converted audio");

        group.MapPut("/settings", async (UpdateAudioCacheSettingsRequest request,
                [FromServices] AudioCacheService service, CancellationToken token) =>
            {
                await service.UpdateSettingsAsync(request, token);
                return Results.Ok(await service.GetStatusAsync(token));
            })
            .WithName("UpdateAudioCacheSettings")
            .WithDescription("Set the cache size limit and what to pre-cache");

        group.MapGet("/tracks", async ([FromServices] AudioCacheService service, CancellationToken token,
                int page = 1, int pageSize = 20, string? state = null) =>
                Results.Ok(await service.GetTracksAsync(page, pageSize, state, token)))
            .WithName("GetPrecachedTracks")
            .WithDescription("List the tracks to keep cached and how far each one is");

        group.MapPost("/tracks", async (AddAudioPrecacheTracksRequest request,
                [FromServices] AudioCacheService service, CancellationToken token) =>
                Results.Ok(await service.AddTracksAsync(request.Ids, token)))
            .WithName("AddPrecachedTracks")
            .WithDescription("Add tracks to the pre-cache list");

        group.MapDelete("/tracks/{id:guid}", async (Guid id,
                [FromServices] AudioCacheService service, CancellationToken token) =>
                await service.RemoveTracksAsync(id, token) > 0 ? Results.NoContent() : Results.NotFound())
            .WithName("RemovePrecachedTrack")
            .WithDescription("Take a track off the pre-cache list");

        group.MapDelete("/tracks", async ([FromServices] AudioCacheService service, CancellationToken token) =>
                Results.Ok(new { removed = await service.RemoveTracksAsync(null, token) }))
            .WithName("ClearPrecachedTracks")
            .WithDescription("Empty the pre-cache list");

        group.MapPost("/match", async (MatchTrackListRequest request,
                [FromServices] AudioCacheService service, CancellationToken token) =>
                Results.Ok(await service.MatchAsync(request, token)))
            .WithName("MatchTrackList")
            .WithDescription("Find the tracks named by an uploaded or pasted song list, without adding them");

        group.MapPost("/check", ([FromServices] AudioPrecacheWorker worker) =>
            {
                worker.RequestCheck(retryFailed: true);
                return Results.Accepted();
            })
            .WithName("CheckPrecachedTracks")
            .WithDescription("Check all pre-cached tracks now and retry failed ones");
    }
}
