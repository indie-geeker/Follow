using Follow.Infrastructure.Services;
using Follow.Shared.Constants;

namespace Follow.Api.Endpoints;

public static class TrackLyricsAdminEndpoints
{
    public sealed record ApplyLyricsRequest(long CandidateId, bool Replace = false);

    public static void MapTrackLyricsAdminEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/admin/tracks").RequireAuthorization(Policies.AdminOnly);
        group.MapGet("/{id:guid}/lyrics/search", async (
            Guid id, string? q, string? artist, TrackLyricsService lyrics, CancellationToken token) =>
            Results.Ok(await lyrics.SearchAsync(id, q, artist, token)));
        group.MapPost("/{id:guid}/lyrics/apply", async (
            Guid id, ApplyLyricsRequest request, TrackLyricsService lyrics, CancellationToken token) =>
        {
            await lyrics.ApplyAsync(id, request.CandidateId, request.Replace, token);
            return Results.NoContent();
        });
        group.MapDelete("/{id:guid}/lyrics", async (Guid id, TrackLyricsService lyrics, CancellationToken token) =>
        {
            await lyrics.DeleteAsync(id, token);
            return Results.NoContent();
        });
        group.MapPost("/lyrics/backfill", async (TrackLyricsService lyrics, CancellationToken token) =>
        {
            var result = await lyrics.BackfillBatchAsync(5, token);
            return Results.Ok(new
            {
                matched = result.Matched,
                processed = result.Processed,
                remaining = result.Remaining
            });
        });
    }
}
