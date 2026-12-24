using System.Security.Claims;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Follow.Shared.DTOs;

namespace Follow.Api.Endpoints;

public static class LibrarySyncEndpoints
{
    public static void MapLibrarySyncEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/admin/library")
            .WithTags("Library Sync")
            .RequireAuthorization(Policies.AdminOnly);

        group.MapGet("/sync/status", GetStatus)
            .WithName("GetLibrarySyncStatus")
            .WithDescription("Get direct-read music library sync status");

        group.MapGet("/sync/runs", GetRuns)
            .WithName("GetLibrarySyncRuns")
            .WithDescription("List historical direct-read music library sync runs");

        group.MapGet("/sync/runs/{id:guid}", async (Guid id, DirectLibrarySyncService service, CancellationToken token) =>
        {
            var run = await service.GetRunAsync(id, token);
            return run == null ? Results.NotFound() : Results.Ok(run);
        }).WithName("GetLibrarySyncRun");

        group.MapPost("/sync", TriggerSync)
            .WithName("TriggerLibrarySync")
            .WithDescription("Trigger a manual direct-read music library sync");

        group.MapDelete("/missing-tracks", PurgeMissingTracks)
            .WithName("PurgeMissingDirectTracks")
            .WithDescription("Permanently remove all missing direct-read track index records");
    }

    private static async Task<IResult> PurgeMissingTracks(
        LibraryRuntimeSettings librarySettings,
        DirectLibrarySyncGate syncGate,
        ITrackService trackService,
        CancellationToken cancellationToken)
    {
        if (!librarySettings.IsDirectMode)
            return Results.Conflict(ApiResponse.Error(409, "当前未启用直读音乐目录模式。"));

        if (!await syncGate.Gate.WaitAsync(0, cancellationToken))
            return Results.Conflict(ApiResponse.Error(409, "曲库同步正在执行中，请等待同步完成后再清理缺失曲目。"));

        try
        {
            return Results.Ok(await trackService.PurgeMissingDirectTracksAsync(cancellationToken));
        }
        catch (DomainConflictException ex)
        {
            return Results.Conflict(ApiResponse.Error(409, ex.Message));
        }
        finally
        {
            syncGate.Gate.Release();
        }
    }

    private static async Task<IResult> GetStatus(
        DirectLibrarySyncService syncService,
        CancellationToken cancellationToken)
    {
        var status = await syncService.GetStatusAsync(cancellationToken);
        return Results.Ok(status);
    }

    private static async Task<IResult> GetRuns(
        DirectLibrarySyncService syncService,
        int page = 1,
        int pageSize = 20,
        CancellationToken cancellationToken = default)
    {
        try
        {
            var runs = await syncService.GetRunsAsync(page, pageSize, cancellationToken);
            return Results.Ok(runs);
        }
        catch (ArgumentOutOfRangeException ex)
        {
            return Results.BadRequest(ApiResponse.Error(400, ex.Message));
        }
    }

    private static async Task<IResult> TriggerSync(
        TriggerLibrarySyncRequest? request,
        ClaimsPrincipal principal,
        DirectLibrarySyncService service,
        CancellationToken cancellationToken)
    {
        Guid? userId = Guid.TryParse(
            principal.FindFirstValue(ClaimTypes.NameIdentifier),
            out var parsed)
            ? parsed
            : null;

        try
        {
            var run = await service.EnqueueAsync(Follow.Core.Entities.LibrarySyncTrigger.Manual, userId,
                request ?? new TriggerLibrarySyncRequest(), cancellationToken);
            return Results.Accepted($"/api/admin/library/sync/runs/{run.Id}", run);
        }
        catch (DomainConflictException ex)
        {
            return Results.Conflict(ApiResponse.Error(409, ex.Message));
        }
    }
}
