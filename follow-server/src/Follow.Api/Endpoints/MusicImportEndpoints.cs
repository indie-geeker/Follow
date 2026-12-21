using System.Security.Claims;
using Follow.Api.Media;
using Follow.Api.RateLimiting;
using Follow.Api.Uploads;
using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Models;
using Follow.Core.Services;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Follow.Shared.DTOs;

namespace Follow.Api.Endpoints;

public static class MusicImportEndpoints
{
    public static void MapMusicImportEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/admin")
            .WithTags("Music Imports")
            .RequireAuthorization(Policies.AdminOnly);

        group.MapPost("/music-imports", CreateBatch).WithName("CreateMusicImport");
        group.MapPost("/music-imports/uploads", Upload)
            .WithName("UploadMusicImport")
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
        group.MapGet("/music-imports", GetBatches).WithName("GetMusicImports");
        group.MapGet("/music-imports/capabilities", GetCapabilities).WithName("GetMusicImportCapabilities");
        group.MapGet("/music-imports/directories", GetDirectories).WithName("GetMusicImportDirectories");
        group.MapGet("/music-imports/{id:guid}", GetBatch).WithName("GetMusicImport");
        group.MapGet("/music-imports/{id:guid}/items", GetItems).WithName("GetMusicImportItems");
        group.MapMethods(
                "/music-imports/items/{itemId:guid}/preview",
                [HttpMethods.Get, HttpMethods.Head],
                Preview)
            .WithName("PreviewMusicImportItem")
            .RequireRateLimiting(RateLimitPolicies.Stream)
            .WithMetadata(ExemptFromGlobalApiRateLimitMetadata.ReadOnlyMedia);
        group.MapGet("/music-imports/{id:guid}/review-groups", GetReviewGroups)
            .WithName("GetMusicImportReviewGroups");
        group.MapGet("/music-imports/review-groups/{groupId:guid}", GetReviewGroup)
            .WithName("GetMusicImportReviewGroup");
        group.MapPut(
                "/music-imports/review-groups/{groupId:guid}/decision",
                SaveReviewDecision)
            .WithName("SaveMusicImportReviewDecision");
        group.MapPost("/music-imports/{id:guid}/review-groups/bulk-decision", BulkDecide)
            .WithName("BulkDecideMusicImportReview");
        group.MapPost("/music-imports/{id:guid}/apply", LockForApply)
            .WithName("ApplyMusicImportReview");
        group.MapPost("/music-imports/{id:guid}/start", Start).WithName("StartMusicImport");
        group.MapPost("/music-imports/{id:guid}/pause", Pause).WithName("PauseMusicImport");
        group.MapPost("/music-imports/{id:guid}/resume", Resume).WithName("ResumeMusicImport");
        group.MapPost("/music-imports/{id:guid}/cancel", Cancel).WithName("CancelMusicImport");
        group.MapPost("/music-imports/{id:guid}/retry-failures", RetryFailures)
            .WithName("RetryMusicImportFailures");
    }

    private static async Task<IResult> CreateBatch(
        CreateMusicImportRequest request,
        ClaimsPrincipal principal,
        IMusicImportService service,
        CancellationToken cancellationToken)
    {
        if (!Guid.TryParse(
                principal.FindFirstValue(ClaimTypes.NameIdentifier),
                out var userId))
            return Results.Unauthorized();

        var batch = await service.CreateBatchAsync(userId, request, cancellationToken);
        return Results.Created($"/api/admin/music-imports/{batch.Id}", batch);
    }

    private static async Task<IResult> Upload(
        IFormFile file,
        string clientRequestId,
        ClaimsPrincipal principal,
        IMusicImportService service,
        CancellationToken cancellationToken)
    {
        if (!Guid.TryParse(
                principal.FindFirstValue(ClaimTypes.NameIdentifier),
                out var userId))
            return Results.Unauthorized();

        await using var stream = file.OpenReadStream();
        var accepted = await service.CreateBrowserUploadAsync(
            userId,
            new BrowserMusicImportUpload(
                stream,
                file.FileName,
                file.ContentType,
                file.Length,
                clientRequestId),
            cancellationToken);
        return Results.Accepted(
            $"/api/admin/music-imports/{accepted.BatchId}",
            accepted);
    }

    private static async Task<IResult> GetBatches(
        IMusicImportService service,
        int page = 1,
        int pageSize = 20,
        string? status = null,
        CancellationToken cancellationToken = default)
    {
        if (!TryParseStatus(status, out MusicImportBatchStatus? parsedStatus))
            return Results.BadRequest(ApiResponse.Error(400, "Invalid import batch status."));
        return Results.Ok(await service.GetBatchesAsync(
            page,
            pageSize,
            parsedStatus,
            cancellationToken));
    }

    private static IResult GetCapabilities(
        MusicImportRuntimeSettings settings,
        AudioFingerprintCapabilityState fingerprintCapability,
        [Microsoft.AspNetCore.Mvc.FromServices] LibraryRuntimeSettings? librarySettings = null)
    {
        var isDirectMode = librarySettings?.IsDirectMode == true;
        var sourceAvailable = false;
        if (!isDirectMode && settings.Enabled)
        {
            try
            {
                var source = new DirectoryInfo(settings.SourceRoot);
                sourceAvailable = source.Exists && !MusicImportPathPolicy.IsReparsePoint(source);
            }
            catch
            {
                sourceAvailable = false;
            }
        }

        var fingerprint = fingerprintCapability.Current;
        var scanEnabled = !isDirectMode && settings.Enabled;
        var browserUploadsEnabled = !isDirectMode && settings.BrowserUploadsEnabled;
        return Results.Ok(new MusicImportCapabilitiesDto(
            scanEnabled,
            !isDirectMode && fingerprintCapability.CanIngest(settings.Enabled),
            sourceAvailable,
            settings.SourceAlias,
            settings.ProcessingConcurrency,
            fingerprint.IsAvailable,
            fingerprint.Version,
            fingerprint.Algorithm,
            fingerprint.ErrorCode,
            fingerprint.ErrorMessage,
            browserUploadsEnabled,
            browserUploadsEnabled && fingerprintCapability.CanIngest(true),
            settings.MaximumFileBytes));
    }

    private static IResult GetDirectories(
        MusicImportDirectoryBrowser browser,
        string? relativeDirectory = null,
        int page = 1,
        int pageSize = 20,
        CancellationToken cancellationToken = default)
    {
        try
        {
            return Results.Ok(browser.Browse(relativeDirectory ?? "", page, pageSize, cancellationToken));
        }
        catch (DirectoryNotFoundException exception)
        {
            return Results.NotFound(ApiResponse.Error(404, exception.Message));
        }
        catch (UnauthorizedAccessException)
        {
            return Results.Json(ApiResponse.Error(403, "服务器没有读取该音乐目录的权限。"), statusCode: 403);
        }
        catch (IOException)
        {
            return Results.Json(ApiResponse.Error(503, "音乐目录暂时无法读取，请稍后重试。"), statusCode: 503);
        }
    }

    private static async Task<IResult> GetBatch(
        Guid id,
        IMusicImportService service,
        CancellationToken cancellationToken)
    {
        var batch = await service.GetBatchAsync(id, cancellationToken);
        return batch == null ? Results.NotFound() : Results.Ok(batch);
    }

    private static async Task<IResult> GetItems(
        Guid id,
        IMusicImportService service,
        int page = 1,
        int pageSize = 50,
        string? status = null,
        CancellationToken cancellationToken = default)
    {
        if (!TryParseStatus(status, out MusicImportItemStatus? parsedStatus))
            return Results.BadRequest(ApiResponse.Error(400, "Invalid import item status."));
        var items = await service.GetItemsAsync(
            id,
            page,
            pageSize,
            parsedStatus,
            cancellationToken);
        return items == null ? Results.NotFound() : Results.Ok(items);
    }

    private static async Task<IResult> Preview(
        Guid itemId,
        IMusicImportPreviewService service,
        CancellationToken cancellationToken)
    {
        try
        {
            var source = await service.OpenAsync(itemId, cancellationToken);
            return source == null ? Results.NotFound() : new SourceStreamResult(source);
        }
        catch (MusicImportSourceChangedException)
        {
            return Results.NotFound();
        }
    }

    private static async Task<IResult> GetReviewGroups(
        Guid id,
        IMusicImportReviewService service,
        int page = 1,
        int pageSize = 20,
        CancellationToken cancellationToken = default)
    {
        var review = await service.GetBatchReviewAsync(id, page, pageSize, cancellationToken);
        return review == null ? Results.NotFound() : Results.Ok(review);
    }

    private static async Task<IResult> GetReviewGroup(
        Guid groupId,
        IMusicImportReviewService service,
        CancellationToken cancellationToken)
    {
        var review = await service.GetGroupAsync(groupId, cancellationToken);
        return review == null ? Results.NotFound() : Results.Ok(review);
    }

    private static async Task<IResult> SaveReviewDecision(
        Guid groupId,
        MusicImportReviewDecisionRequest request,
        ClaimsPrincipal principal,
        IMusicImportReviewService service,
        CancellationToken cancellationToken)
    {
        if (!TryGetUserId(principal, out var userId)) return Results.Unauthorized();
        try
        {
            return Results.Ok(await service.SaveDecisionAsync(
                groupId,
                userId,
                request,
                cancellationToken));
        }
        catch (MusicImportReviewConflictException exception)
        {
            return Results.Conflict(exception.Current);
        }
        catch (DomainValidationException exception)
        {
            return Results.BadRequest(ApiResponse.Error(400, exception.Message));
        }
        catch (DomainNotFoundException)
        {
            return Results.NotFound();
        }
    }

    private static async Task<IResult> BulkDecide(
        Guid id,
        MusicImportBulkDecisionRequest request,
        ClaimsPrincipal principal,
        IMusicImportReviewService service,
        CancellationToken cancellationToken)
    {
        if (!TryGetUserId(principal, out var userId)) return Results.Unauthorized();
        return Results.Ok(await service.BulkDecideAsync(id, userId, request, cancellationToken));
    }

    private static async Task<IResult> LockForApply(
        Guid id,
        MusicImportLockRequest request,
        ClaimsPrincipal principal,
        IMusicImportReviewService service,
        CancellationToken cancellationToken)
    {
        if (!TryGetUserId(principal, out var userId)) return Results.Unauthorized();
        try
        {
            return Results.Ok(await service.LockBatchAsync(
                id,
                userId,
                request,
                cancellationToken));
        }
        catch (MusicImportReviewConflictException exception)
        {
            return Results.Conflict(exception.Current);
        }
        catch (DomainValidationException exception)
        {
            return Results.BadRequest(ApiResponse.Error(400, exception.Message));
        }
        catch (DomainNotFoundException)
        {
            return Results.NotFound();
        }
    }

    private static Task<IResult> Start(
        Guid id,
        IMusicImportService service,
        CancellationToken cancellationToken) =>
        ExecuteAction(service.StartAsync(id, cancellationToken));

    private static Task<IResult> Pause(
        Guid id,
        IMusicImportService service,
        CancellationToken cancellationToken) =>
        ExecuteAction(service.PauseAsync(id, cancellationToken));

    private static Task<IResult> Resume(
        Guid id,
        IMusicImportService service,
        CancellationToken cancellationToken) =>
        ExecuteAction(service.ResumeAsync(id, cancellationToken));

    private static Task<IResult> Cancel(
        Guid id,
        IMusicImportService service,
        CancellationToken cancellationToken) =>
        ExecuteAction(service.CancelAsync(id, cancellationToken));

    private static Task<IResult> RetryFailures(
        Guid id,
        IMusicImportService service,
        CancellationToken cancellationToken) =>
        ExecuteAction(service.RetryFailuresAsync(id, cancellationToken));

    private static async Task<IResult> ExecuteAction(
        Task<MusicImportBatchDto?> action)
    {
        var batch = await action;
        return batch == null ? Results.NotFound() : Results.Ok(batch);
    }

    private static bool TryParseStatus<TStatus>(
        string? value,
        out TStatus? status)
        where TStatus : struct, Enum
    {
        status = null;
        if (string.IsNullOrWhiteSpace(value)) return true;
        if (int.TryParse(value, out _) ||
            !Enum.TryParse<TStatus>(value, ignoreCase: true, out var parsed) ||
            !Enum.IsDefined(parsed))
            return false;
        status = parsed;
        return true;
    }

    private static bool TryGetUserId(ClaimsPrincipal principal, out Guid userId) =>
        Guid.TryParse(principal.FindFirstValue(ClaimTypes.NameIdentifier), out userId);
}
