using System.Reflection;
using System.Text.Json;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.Extensions.DependencyInjection;

namespace Follow.Api.Tests;

public class ServerDiscoveryEndpointTests
{
    private static readonly Assembly ApiAssembly = typeof(Program).Assembly;

    [Fact]
    public void Program_RegistersValidatedInstanceAndMapsDiscoveryBeforeAuthenticationRoutes()
    {
        var serverRoot = Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../"));
        var source = File.ReadAllText(Path.Combine(serverRoot, "src/Follow.Api/Program.cs"));

        Assert.Contains("InstanceOptions.SectionName", source);
        Assert.Contains("ToRuntimeSettings(builder.Environment.EnvironmentName)", source);
        var discoveryIndex = source.IndexOf("app.MapInstanceEndpoints()", StringComparison.Ordinal);
        var authIndex = source.IndexOf("app.MapAuthEndpoints()", StringComparison.Ordinal);
        Assert.True(discoveryIndex >= 0 && discoveryIndex < authIndex);
    }

    [Fact]
    public async Task AnonymousDiscovery_ReturnsStablePublicContractWithoutSecrets()
    {
        var runtime = CreateRuntimeSettings();
        var builder = WebApplication.CreateBuilder();
        builder.Services.AddAuthorization();
        builder.Services.AddSingleton(runtime.GetType(), runtime);
        var app = builder.Build();

        MapInstanceEndpoints(app);

        var endpoint = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .OfType<RouteEndpoint>()
            .Single(candidate => candidate.RoutePattern.RawText == "/.well-known/follow");
        Assert.Equal([HttpMethods.Get], endpoint.Metadata.GetMetadata<HttpMethodMetadata>()!.HttpMethods);
        Assert.NotNull(endpoint.Metadata.GetMetadata<IAllowAnonymous>());

        var context = new DefaultHttpContext
        {
            RequestServices = app.Services
        };
        context.Request.Method = HttpMethods.Get;
        context.Request.Path = "/.well-known/follow";
        context.Response.Body = new MemoryStream();

        await endpoint.RequestDelegate!(context);

        Assert.Equal(StatusCodes.Status200OK, context.Response.StatusCode);
        Assert.Equal("no-store", context.Response.Headers.CacheControl.ToString());
        Assert.False(context.Response.Headers.ContainsKey("WWW-Authenticate"));
        context.Response.Body.Position = 0;
        using var document = await JsonDocument.ParseAsync(context.Response.Body);
        var root = document.RootElement;
        Assert.Equal("0d42c6af-0e45-4cd4-aef8-7ed602f191aa", root.GetProperty("instanceId").GetString());
        Assert.Equal("Family Music", root.GetProperty("instanceName").GetString());
        Assert.Equal(1, root.GetProperty("protocolVersion").GetInt32());
        Assert.Equal("0.1.0", root.GetProperty("minimumClientVersion").GetString());
        Assert.Equal("/api", root.GetProperty("apiBasePath").GetString());
        Assert.True(root.GetProperty("capabilities").GetProperty("invitations").GetBoolean());
        Assert.True(root.GetProperty("capabilities").GetProperty("accountDeletion").GetBoolean());
        Assert.True(root.GetProperty("capabilities").GetProperty("rangeStreaming").GetBoolean());
        Assert.True(root.GetProperty("capabilities").GetProperty("lyrics").GetBoolean());
        Assert.True(root.GetProperty("capabilities").GetProperty("offlineDownloads").GetBoolean());
        Assert.Equal("https://music.example.com/privacy", root.GetProperty("privacyPolicyUrl").GetString());
        Assert.Equal("https://music.example.com/terms", root.GetProperty("termsUrl").GetString());
        Assert.Equal("https://music.example.com/support", root.GetProperty("supportUrl").GetString());

        var json = root.GetRawText();
        Assert.DoesNotContain("localhost", json, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("Password", json, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("Secret", json, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("SourceRoot", json, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("FilePath", json, StringComparison.OrdinalIgnoreCase);
    }

    private static object CreateRuntimeSettings()
    {
        var optionsType = ApiAssembly.GetType("Follow.Api.Configuration.InstanceOptions");
        Assert.NotNull(optionsType);
        var capabilitiesType = ApiAssembly.GetType("Follow.Api.Configuration.InstanceCapabilitiesOptions");
        Assert.NotNull(capabilitiesType);

        var options = Activator.CreateInstance(optionsType)!;
        Set(options, "InstanceId", "0d42c6af-0e45-4cd4-aef8-7ed602f191aa");
        Set(options, "InstanceName", "Family Music");
        Set(options, "ProtocolVersion", 1);
        Set(options, "MinimumClientVersion", "0.1.0");
        Set(options, "ApiBasePath", "/api");
        Set(options, "PrivacyPolicyUrl", "https://music.example.com/privacy");
        Set(options, "TermsUrl", "https://music.example.com/terms");
        Set(options, "SupportUrl", "https://music.example.com/support");

        var capabilities = Activator.CreateInstance(capabilitiesType)!;
        Set(capabilities, "Invitations", true);
        Set(capabilities, "AccountDeletion", true);
        Set(capabilities, "RangeStreaming", true);
        Set(capabilities, "Lyrics", true);
        Set(capabilities, "OfflineDownloads", true);
        Set(options, "Capabilities", capabilities);

        var method = optionsType.GetMethod("ToRuntimeSettings", BindingFlags.Instance | BindingFlags.Public);
        Assert.NotNull(method);
        return method.Invoke(options, ["Production"])!;
    }

    private static void MapInstanceEndpoints(IEndpointRouteBuilder app)
    {
        var endpointsType = ApiAssembly.GetType("Follow.Api.Endpoints.InstanceEndpoints");
        Assert.NotNull(endpointsType);
        var method = endpointsType.GetMethod(
            "MapInstanceEndpoints",
            BindingFlags.Static | BindingFlags.Public);
        Assert.NotNull(method);
        method.Invoke(null, [app]);
    }

    private static void Set(object target, string property, object? value)
    {
        var info = target.GetType().GetProperty(property);
        Assert.NotNull(info);
        info.SetValue(target, value);
    }
}
