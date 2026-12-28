using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;

namespace Follow.Api.Endpoints;

public static class HealthEndpoints
{
    // Shorter than the container health check's 5 seconds, so a stalled dependency still gets an answer.
    private static readonly TimeSpan DependencyTimeout = TimeSpan.FromSeconds(3);

    public static void MapHealthEndpoints(this IEndpointRouteBuilder app)
    {
        app.MapGet("/health", () => Results.Ok(new { status = "healthy", timestamp = DateTime.UtcNow }))
            .WithTags("Health");
        app.MapGet("/health/ready", GetReadinessAsync)
            .WithTags("Health");
    }

    private static async Task<IResult> GetReadinessAsync(
        FollowDbContext database,
        IStorageService storage,
        AudioFingerprintCapabilityState fingerprintCapability,
        LibraryRuntimeSettings librarySettings,
        CancellationToken cancellationToken)
    {
        var fingerprint = fingerprintCapability.Current;
        var libraryMode = librarySettings.IsDirectMode ? "direct" : "managed";

        string? errorCode = null;
        if (!await RespondsAsync(database.Database.CanConnectAsync, cancellationToken))
            errorCode = "DATABASE_UNAVAILABLE";
        else if (!await RespondsAsync(token => CanReadStorageAsync(storage, token), cancellationToken))
            errorCode = "STORAGE_UNAVAILABLE";
        else if (librarySettings.IsDirectMode)
        {
            if (!await DirectLibrarySource.IsOnlineAsync(database, librarySettings, cancellationToken))
                errorCode = "DIRECT_LIBRARY_UNAVAILABLE";
        }
        else if (!fingerprint.IsAvailable)
            errorCode = fingerprint.ErrorCode;

        var ready = errorCode == null && (librarySettings.IsDirectMode || fingerprint.IsAvailable);
        return Results.Json(
            new
            {
                status = ready ? "ready" : "not-ready",
                libraryMode,
                errorCode,
                fingerprintAvailable = fingerprint.IsAvailable,
                fingerprintVersion = fingerprint.Version,
                fingerprintAlgorithm = fingerprint.Algorithm,
                timestamp = DateTime.UtcNow
            },
            statusCode: ready ? StatusCodes.Status200OK : StatusCodes.Status503ServiceUnavailable);
    }

    /// <summary>A missing object is a valid answer; only an unreachable backend throws.</summary>
    private static async Task<bool> CanReadStorageAsync(IStorageService storage, CancellationToken cancellationToken)
    {
        await storage.GetObjectMetadataAsync("health/ready", cancellationToken);
        return true;
    }

    private static async Task<bool> RespondsAsync(
        Func<CancellationToken, Task<bool>> check,
        CancellationToken cancellationToken)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(DependencyTimeout);
        try
        {
            return await check(timeout.Token).WaitAsync(timeout.Token);
        }
        catch (Exception) when (!cancellationToken.IsCancellationRequested)
        {
            return false;
        }
    }
}
