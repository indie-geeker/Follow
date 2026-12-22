using Follow.Api.Auth;
using Follow.Api.Endpoints;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.Extensions.DependencyInjection;

namespace Follow.Api.Tests;

public class InvitationEndpointContractTests
{
    [Fact]
    public void Routes_ExposeBodyBasedInvitationFlowWithoutPasswordCreationEndpoints()
    {
        var builder = WebApplication.CreateBuilder();
        builder.Services.AddAuthorization();
        builder.Services.AddScoped<IInvitationService>(_ => null!);
        builder.Services.AddScoped<IAuthService>(_ => null!);
        builder.Services.AddScoped<IAdminService>(_ => null!);
        builder.Services.AddScoped<TrackMetadataBackfillService>(_ => null!);
        builder.Services.AddSingleton<AuthCookieManager>();
        var app = builder.Build();
        app.MapAuthEndpoints();
        app.MapAdminEndpoints();

        var routes = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .OfType<RouteEndpoint>()
            .Select(endpoint => new
            {
                Endpoint = endpoint,
                Route = endpoint.RoutePattern.RawText,
                Methods = endpoint.Metadata.GetMetadata<HttpMethodMetadata>()?.HttpMethods ?? []
            })
            .ToArray();

        Assert.DoesNotContain(routes, route =>
            route.Route == "/api/auth/register" && route.Methods.Contains(HttpMethods.Post));
        Assert.DoesNotContain(routes, route =>
            route.Route == "/api/admin/users" && route.Methods.Contains(HttpMethods.Post));

        var inspect = Assert.Single(routes, route =>
            route.Route == "/api/auth/invitations/inspect" && route.Methods.Contains(HttpMethods.Post));
        var accept = Assert.Single(routes, route =>
            route.Route == "/api/auth/invitations/accept" && route.Methods.Contains(HttpMethods.Post));
        Assert.NotNull(inspect.Endpoint.Metadata.GetMetadata<IAllowAnonymous>());
        Assert.NotNull(accept.Endpoint.Metadata.GetMetadata<IAllowAnonymous>());

        var issue = Assert.Single(routes, route =>
            route.Route == "/api/admin/invitations" && route.Methods.Contains(HttpMethods.Post));
        Assert.Contains(
            issue.Endpoint.Metadata.GetOrderedMetadata<IAuthorizeData>(),
            metadata => metadata.Policy == Policies.AdminOnly);

        Assert.DoesNotContain(routes, route =>
            route.Route?.Contains("{token", StringComparison.OrdinalIgnoreCase) == true);
    }

    [Fact]
    public void AnonymousInvitationEndpoints_HaveDedicatedRateLimitPolicies()
    {
        var serverRoot = Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../"));
        var endpoints = File.ReadAllText(Path.Combine(
            serverRoot,
            "src/Follow.Api/Endpoints/AuthEndpoints.cs"));
        var rateLimits = File.ReadAllText(Path.Combine(
            serverRoot,
            "src/Follow.Api/RateLimiting/RateLimitConfiguration.cs"));

        Assert.Contains("RateLimitPolicies.InvitationInspect", endpoints);
        Assert.Contains("RateLimitPolicies.InvitationAccept", endpoints);
        Assert.Contains("InvitationInspect", rateLimits);
        Assert.Contains("InvitationAccept", rateLimits);
    }
}
