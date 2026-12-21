using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Server.IIS;

namespace Follow.Api.Uploads;

public sealed record RequestBodySizeLimitMetadata(long MaxRequestBodySize);

public static class UploadLimitConfiguration
{
    public const long DefaultMaxRequestBodyBytes = 10L * 1024 * 1024;
    public const long CoverUploadRequestBodyBytes = 11L * 1024 * 1024;
    public const long MaxRequestBodyBytes = 500L * 1024 * 1024;

    public static IServiceCollection AddFollowUploadLimits(
        this IServiceCollection services)
    {
        services.Configure<FormOptions>(options =>
            options.MultipartBodyLengthLimit = MaxRequestBodyBytes);
        services.Configure<IISServerOptions>(options =>
            options.MaxRequestBodySize = DefaultMaxRequestBodyBytes);
        return services;
    }

    public static IWebHostBuilder ConfigureFollowUploadLimits(
        this IWebHostBuilder webHost)
    {
        webHost.ConfigureKestrel(options =>
            options.Limits.MaxRequestBodySize = DefaultMaxRequestBodyBytes);
        return webHost;
    }

    public static TBuilder WithMaxRequestBodySize<TBuilder>(
        this TBuilder builder,
        long maxRequestBodySize)
        where TBuilder : IEndpointConventionBuilder =>
        builder.WithMetadata(new RequestBodySizeLimitMetadata(maxRequestBodySize));

    public static IApplicationBuilder UseEndpointRequestBodySizeLimits(
        this IApplicationBuilder app)
    {
        return app.Use(async (context, next) =>
        {
            var metadata = context.GetEndpoint()?.Metadata.GetMetadata<RequestBodySizeLimitMetadata>();
            if (metadata != null)
            {
                var feature = context.Features.Get<IHttpMaxRequestBodySizeFeature>();
                if (feature is { IsReadOnly: false })
                    feature.MaxRequestBodySize = metadata.MaxRequestBodySize;
            }

            await next(context);
        });
    }
}
