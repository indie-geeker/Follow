using System.Security.Claims;
using Follow.Api.RateLimiting;
using Follow.Api.Uploads;
using Follow.Core.Exceptions;
using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;

namespace Follow.Api.Endpoints;

public static class MusicImportFolderUploadEndpoints
{
    public static void MapMusicImportFolderUploadEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/admin/music-imports/folder-uploads")
            .WithTags("Music Imports").RequireAuthorization(Policies.AdminOnly);
        group.MapPost("", (CreateMusicImportFolderUploadRequest request, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.CreateAsync(UserId(user), request, token), StatusCodes.Status201Created));
        group.MapGet("/{id:guid}", (Guid id, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.GetAsync(UserId(user), id, token)));
        group.MapGet("/{id:guid}/files", (Guid id, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token, int page = 1, int pageSize = 50) =>
            Run(() => service.GetFilesAsync(UserId(user), id, page, pageSize, token)));
        group.MapPost("/{id:guid}/files", (Guid id, RegisterMusicImportUploadFilesRequest request, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.RegisterFilesAsync(UserId(user), id, request, token)))
            .WithMetadata(ExemptFromGlobalApiRateLimitMetadata.FolderUploadLifecycle);
        group.MapPost("/{id:guid}/seal", (Guid id, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.SealManifestAsync(UserId(user), id, token)));
        group.MapGet("/{id:guid}/files/{fileId:guid}", (Guid id, Guid fileId, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.GetFileAsync(UserId(user), id, fileId, token)))
            .WithMetadata(ExemptFromGlobalApiRateLimitMetadata.FolderUploadLifecycle);
        group.MapPut("/{id:guid}/files/{fileId:guid}/parts/{partNumber:int}", (
            Guid id, Guid fileId, int partNumber, HttpContext http, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.PutPartAsync(UserId(http.User), id, fileId, partNumber,
                http.Request.ContentLength ?? -1, http.Request.Headers["X-Chunk-SHA256"].ToString(), http.Request.Body, token)))
            .RequireRateLimiting(RateLimitPolicies.FolderUpload)
            .WithMetadata(ExemptFromGlobalApiRateLimitMetadata.FolderUploadLifecycle)
            .WithMaxRequestBodySize(UploadLimitConfiguration.MaxRequestBodyBytes);
        group.MapPost("/{id:guid}/files/{fileId:guid}/complete", (Guid id, Guid fileId, CompleteFileLyricsRequest? request, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.CompleteFileAsync(UserId(user), id, fileId, token, request?.Sidecar)))
            .RequireRateLimiting(RateLimitPolicies.FolderUpload)
            .WithMetadata(ExemptFromGlobalApiRateLimitMetadata.FolderUploadLifecycle);
        group.MapPost("/{id:guid}/complete", (Guid id, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.CompleteAsync(UserId(user), id, token)));
        group.MapPost("/{id:guid}/cancel", (Guid id, ClaimsPrincipal user, MusicImportFolderUploadService service, CancellationToken token) =>
            Run(() => service.CancelAsync(UserId(user), id, token)));
    }

    public sealed record CompleteFileLyricsRequest(byte[]? Sidecar);

    private static Guid UserId(ClaimsPrincipal principal) => Guid.TryParse(principal.FindFirstValue(ClaimTypes.NameIdentifier), out var id)
        ? id : throw new DomainUnauthorizedException("无效的登录会话。");
    private static async Task<IResult> Run<T>(Func<Task<T>> action, int statusCode = StatusCodes.Status200OK)
    {
        try { return Results.Json(await action(), statusCode: statusCode); }
        catch (DomainNotFoundException) { return Results.NotFound(ApiResponse.Error(404, "上传任务或文件不存在。")); }
        catch (DbUpdateException) { return Results.Conflict(ApiResponse.Error(409, "上传状态已变化，请刷新后重试。")); }
    }
}
