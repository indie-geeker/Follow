using Follow.Api.Configuration;
using Follow.Shared.DTOs;

namespace Follow.Api.Endpoints;

public static class InstanceEndpoints
{
    public static void MapInstanceEndpoints(this IEndpointRouteBuilder app)
    {
        app.MapGet("/.well-known/follow", GetDiscovery)
            .WithName("GetFollowServerDiscovery")
            .WithTags("Instance")
            .AllowAnonymous();
    }

    public static IResult GetDiscovery(
        HttpContext context,
        InstanceRuntimeSettings instance)
    {
        context.Response.Headers.CacheControl = "no-store";
        return Results.Ok(new ServerDiscoveryDto(
            instance.InstanceId,
            instance.InstanceName,
            instance.ProtocolVersion,
            instance.MinimumClientVersion,
            instance.ApiBasePath,
            new ServerDiscoveryCapabilitiesDto(
                instance.Capabilities.Invitations,
                instance.Capabilities.AccountDeletion,
                instance.Capabilities.RangeStreaming,
                instance.Capabilities.Lyrics,
                instance.Capabilities.OfflineDownloads),
            instance.PrivacyPolicyUrl.AbsoluteUri,
            instance.TermsUrl.AbsoluteUri,
            instance.SupportUrl.AbsoluteUri));
    }
}
