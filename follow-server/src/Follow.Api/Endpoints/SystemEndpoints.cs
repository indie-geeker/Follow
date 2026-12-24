using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.DTOs;

namespace Follow.Api.Endpoints;

public static class SystemEndpoints
{
    public static void MapSystemEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/system")
            .WithTags("System")
            .RequireAuthorization();

        group.MapGet("/capabilities", GetCapabilities)
            .WithName("GetSystemCapabilities")
            .WithDescription("Get active library, storage, and media capabilities");
    }

    private static IResult GetCapabilities(
        StorageRuntimeSettings storageSettings,
        LibraryRuntimeSettings librarySettings,
        MusicImportRuntimeSettings importSettings,
        AudioFingerprintCapabilityState fingerprintCapability,
        LrcLibClient lyrics,
        AudioTranscodeCache transcoding)
    {
        var provider = storageSettings.Provider == StorageProviderKind.Local
            ? "local"
            : "minio";
        var libraryMode = librarySettings.IsDirectMode ? "direct" : "managed";

        return Results.Ok(new SystemCapabilitiesDto(
            LibraryMode: libraryMode,
            StorageProvider: provider,
            CanUpload: !librarySettings.IsDirectMode &&
                importSettings.BrowserUploadsEnabled &&
                fingerprintCapability.CanIngest(true),
            CanDirectSync: librarySettings.IsDirectMode,
            DirectLibraryAlias: librarySettings.IsDirectMode ? librarySettings.DirectAlias : null,
            LrcLibEnabled: lyrics.Enabled,
            Transcoding: new TranscodingCapabilitiesDto(
                transcoding.Enabled,
                transcoding.Available,
                transcoding.Available ? ["original", .. AudioTranscodeCache.Profiles.Keys] : ["original"]),
            CanScanImport: !librarySettings.IsDirectMode && importSettings.Enabled,
            TrackFilters: true));
    }
}
