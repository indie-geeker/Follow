using System.Text;
using System.Security.Claims;
using Follow.Api.Auth;
using Follow.Api.Configuration;
using Follow.Api.Endpoints;
using Follow.Api.Middleware;
using Follow.Api.RateLimiting;
using Follow.Api.Security;
using Follow.Api.Uploads;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Services;
using Follow.Shared.Constants;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

var builder = WebApplication.CreateBuilder(args);
builder.WebHost.ConfigureFollowUploadLimits();
builder.Services.AddFollowUploadLimits();

// Add services to the container
var instanceOptions = builder.Configuration
    .GetSection(InstanceOptions.SectionName)
    .Get<InstanceOptions>() ?? new InstanceOptions();
var instanceSettings = instanceOptions.ToRuntimeSettings(builder.Environment.EnvironmentName);
builder.Services.AddSingleton(instanceSettings);

// Database
var defaultConnection = GetRequiredConnectionString(builder.Configuration);
builder.Services.AddDbContext<FollowDbContext>(options =>
    options.UseNpgsql(defaultConnection));

// Services
builder.Services.AddTransient<GlobalExceptionHandler>();
builder.Services.AddScoped<IPasswordHasher, PasswordHasher>();
builder.Services.AddScoped<IJwtService, JwtService>();
builder.Services.AddScoped<IInvitationService, InvitationService>();
builder.Services.AddScoped<IAuthService, AuthService>();
builder.Services.AddSingleton<RefreshTokenProtector>();
builder.Services.AddSingleton<AuthCookieManager>();
builder.Services.AddFollowRateLimiting(builder.Configuration);
builder.Services.AddScoped<StorageDeletionQueue>();
builder.Services.Configure<TranscodingOptions>(builder.Configuration.GetSection("Transcoding"));
builder.Services.AddSingleton<AudioTranscodeCache>();
builder.Services.AddHostedService(services => services.GetRequiredService<AudioTranscodeCache>());
builder.Services.AddSingleton<AudioPrecacheWorker>();
builder.Services.AddHostedService(services => services.GetRequiredService<AudioPrecacheWorker>());
builder.Services.AddScoped<AudioCacheService>();
builder.Services.Configure<LrcLibOptions>(builder.Configuration.GetSection("Lyrics:LrcLib"));
builder.Services.AddSingleton<LyricsBackfillGate>();
builder.Services.AddScoped<TrackLyricsService>();
builder.Services.AddHostedService<LyricsAutoFetchWorker>();
builder.Services.AddSingleton(services =>
{
    var optionsMonitor = services.GetRequiredService<Microsoft.Extensions.Options.IOptions<LrcLibOptions>>();
    var options = optionsMonitor.Value;
    var rawUrl = string.IsNullOrWhiteSpace(options.BaseUrl)
        ? "https://lrclib.net/"
        : options.BaseUrl.Trim();
    if (!Uri.TryCreate(rawUrl.TrimEnd('/') + "/", UriKind.Absolute, out var baseUri) ||
        !string.Equals(baseUri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
    {
        if (options.Enabled)
            throw new InvalidOperationException("Lyrics:LrcLib:BaseUrl 必须为有效的 HTTPS 地址。");
        baseUri = new Uri("https://lrclib.net/");
    }
    var client = new HttpClient(new SocketsHttpHandler
    {
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        AllowAutoRedirect = false
    });
    client.BaseAddress = baseUri;
    client.Timeout = TimeSpan.FromSeconds(10);
    client.MaxResponseContentBufferSize = 2 * 1024 * 1024;
    client.DefaultRequestHeaders.UserAgent.ParseAdd("FollowMusic/1.0 (+https://github.com/indie-geeker/Follow)");
    return new LrcLibClient(client, optionsMonitor);
});
builder.Services.AddHostedService<StorageDeletionWorker>();
builder.Services.Configure<AudioFingerprintOptions>(
    builder.Configuration.GetSection(AudioFingerprintOptions.SectionName));
builder.Services.AddSingleton<IAudioFingerprintService, FpcalcAudioFingerprintService>();
builder.Services.AddSingleton<AudioFingerprintCapabilityState>();
builder.Services.AddHostedService<AudioFingerprintCapabilityInitializer>();
builder.Services.Configure<MusicImportOptions>(
    builder.Configuration.GetSection(MusicImportOptions.SectionName));
var musicImportOptions = builder.Configuration
    .GetSection(MusicImportOptions.SectionName)
    .Get<MusicImportOptions>() ?? new MusicImportOptions();
var musicImportSettings = musicImportOptions.ToRuntimeSettings();
builder.Services.AddSingleton(musicImportSettings);
builder.Services.AddSingleton<MusicImportDirectoryBrowser>();
builder.Services.AddSingleton<MusicImportUploadGate>();
builder.Services.AddScoped<MusicImportFolderUploadService>();
builder.Services.AddScoped<MusicImportScanner>();
builder.Services.AddScoped<IMusicImportSourceReader, MusicImportSourceReader>();
builder.Services.AddScoped<MusicImportAnalysisProcessor>();
builder.Services.AddScoped<MusicImportGroupingService>();
builder.Services.AddScoped<IMusicImportPreviewService, MusicImportPreviewService>();
builder.Services.AddScoped<IMusicImportReviewService, MusicImportReviewService>();
builder.Services.AddScoped<IMusicImportApplyService, MusicImportApplyService>();
builder.Services.AddScoped<IMusicImportService, MusicImportService>();
builder.Services.AddSingleton<IAudioMetadataExtractor, TagLibAudioMetadataExtractor>();
builder.Services.AddSingleton<EmbeddedTrackAssetWriter>();
builder.Services.AddSingleton<TrackMetadataBackfillGate>();
builder.Services.AddScoped<TrackMetadataBackfillService>();
builder.Services.Configure<LibraryOptions>(
    builder.Configuration.GetSection(LibraryOptions.SectionName));
var libraryOptions = builder.Configuration
    .GetSection(LibraryOptions.SectionName)
    .Get<LibraryOptions>() ?? new LibraryOptions();
var librarySettings = libraryOptions.ToRuntimeSettings();
builder.Services.AddSingleton(librarySettings);
// Always register MusicImportUploadCleanupWorker so any historical incomplete uploads
// left over before switching Managed -> Direct are still expired and purged from disk.
builder.Services.AddHostedService<MusicImportUploadCleanupWorker>();
if (!librarySettings.IsDirectMode)
{
    builder.Services.AddHostedService<MusicImportWorker>();
}
builder.Services.AddSingleton<DirectLibrarySyncGate>();
builder.Services.AddScoped<ITrackMediaResolver, TrackMediaResolver>();
builder.Services.AddScoped<DirectLibrarySyncService>();
builder.Services.AddHostedService<DirectLibrarySyncWorker>();

builder.Services.Configure<StorageOptions>(
    builder.Configuration.GetSection(StorageOptions.SectionName));
var storageOptions = builder.Configuration
    .GetSection(StorageOptions.SectionName)
    .Get<StorageOptions>() ?? new StorageOptions();
var storageSettings = storageOptions.ToRuntimeSettings();
if (librarySettings.IsDirectMode && storageSettings.Provider == StorageProviderKind.Local &&
    (Follow.Core.Services.MusicImportPathPolicy.IsWithinRoot(librarySettings.DirectRoot, storageSettings.LocalRoot) ||
     Follow.Core.Services.MusicImportPathPolicy.IsWithinRoot(storageSettings.LocalRoot, librarySettings.DirectRoot)))
    throw new InvalidOperationException("直读音乐目录与本地托管存储目录不可重叠。");
if (!librarySettings.IsDirectMode && musicImportSettings.Enabled &&
    storageSettings.Provider == StorageProviderKind.Local &&
    (Follow.Core.Services.MusicImportPathPolicy.IsWithinRoot(musicImportSettings.SourceRoot, storageSettings.LocalRoot) ||
     Follow.Core.Services.MusicImportPathPolicy.IsWithinRoot(storageSettings.LocalRoot, musicImportSettings.SourceRoot)))
    throw new InvalidOperationException("导入源目录与本地托管存储目录不可重叠。");
builder.Services.AddSingleton(storageSettings);
if (storageSettings.Provider == StorageProviderKind.Local)
{
    builder.Services.AddSingleton<IStorageService, LocalFileStorageService>();
}
else
{
    builder.Services.AddSingleton<IStorageService, MinioStorageService>();
}
builder.Services.AddScoped<IArtistService, ArtistService>();
builder.Services.AddScoped<IAlbumService, AlbumService>();
builder.Services.AddScoped<ITrackService, TrackService>();
builder.Services.AddScoped<IPlaylistService, PlaylistService>();
builder.Services.AddOptions<AuthOptions>()
    .BindConfiguration(AuthOptions.SectionName)
    .Validate(options => Enum.IsDefined(options.RegistrationMode), "无效的注册模式")
    .ValidateOnStart();
builder.Services.AddScoped<IUserMusicService, UserMusicService>();
builder.Services.AddScoped<IAdminService, AdminService>();
builder.Services.Configure<AdminAccountOptions>(
    builder.Configuration.GetSection(AdminAccountOptions.SectionName));
builder.Services.AddScoped<AdminAccountInitializer>();
builder.Services.AddScoped<ITagService, TagService>();

// JWT Authentication
var jwtSettings = builder.Configuration.GetSection("JwtSettings");
var secretKey = GetRequiredJwtSecret(builder.Configuration);

builder.Services.AddAuthentication(options =>
{
    options.DefaultAuthenticateScheme = JwtBearerDefaults.AuthenticationScheme;
    options.DefaultChallengeScheme = JwtBearerDefaults.AuthenticationScheme;
})
.AddJwtBearer(options =>
{
    options.TokenValidationParameters = new TokenValidationParameters
    {
        ValidateIssuer = true,
        ValidateAudience = true,
        ValidateLifetime = true,
        ValidateIssuerSigningKey = true,
        ValidIssuer = jwtSettings["Issuer"],
        ValidAudience = jwtSettings["Audience"],
        IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(secretKey))
    };

    options.Events = new JwtBearerEvents
    {
        OnMessageReceived = context =>
        {
            if (string.IsNullOrWhiteSpace(context.Token) &&
                !context.Request.Headers.ContainsKey("Authorization"))
            {
                context.Token = context.Request.Cookies[AuthCookieManager.AccessCookieName];
            }

            return Task.CompletedTask;
        },
        OnTokenValidated = async context =>
        {
            var principal = context.Principal;
            if (!Guid.TryParse(
                    principal?.FindFirstValue(ClaimTypes.NameIdentifier),
                    out var userId) ||
                !Guid.TryParse(principal?.FindFirstValue("sid"), out var sessionId))
            {
                context.Fail("Invalid session claims");
                return;
            }

            var authService = context.HttpContext.RequestServices
                .GetRequiredService<IAuthService>();
            if (!await authService.IsSessionActiveAsync(userId, sessionId))
                context.Fail("Session revoked or expired");
        },
        OnChallenge = context =>
        {
            context.HandleResponse();
            context.Response.StatusCode = StatusCodes.Status401Unauthorized;
            context.Response.ContentType = "application/json";
            
            var response = Follow.Shared.DTOs.ApiResponse.Error(StatusCodes.Status401Unauthorized, "Unauthorized");
            return context.Response.WriteAsJsonAsync(response);
        },
        OnForbidden = context =>
        {
            context.Response.StatusCode = StatusCodes.Status403Forbidden;
            context.Response.ContentType = "application/json";
            
            var response = Follow.Shared.DTOs.ApiResponse.Error(StatusCodes.Status403Forbidden, "Forbidden");
            return context.Response.WriteAsJsonAsync(response);
        }
    };
});

// Authorization policies
builder.Services.AddAuthorizationBuilder()
    .AddPolicy(Policies.AdminOnly, policy => policy.RequireRole(Roles.Admin))
    .AddPolicy(Policies.UserOnly, policy => policy.RequireRole(Roles.Admin, Roles.Member));

// Swagger
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen();

var app = builder.Build();

// Configure the HTTP request pipeline
if (app.Environment.IsDevelopment())
{
    app.UseSwagger();
    app.UseSwaggerUI();
}

app.UseFollowForwardedHeaders(builder.Configuration);
app.UseMiddleware<GlobalExceptionHandler>();
app.UseDefaultFiles();
app.UseStaticFiles();
app.UseEndpointRequestBodySizeLimits();
app.UseAuthentication();
app.UseRateLimiter();
app.UseAuthorization();

// Map API endpoints
app.MapInstanceEndpoints();
app.MapAuthEndpoints();
app.MapTrackEndpoints();
app.MapTrackLyricsAdminEndpoints();
app.MapArtistEndpoints();
app.MapAlbumEndpoints();
app.MapPlaylistEndpoints();
app.MapUserMusicEndpoints();
app.MapAdminEndpoints();
app.MapTagEndpoints();
app.MapMusicImportEndpoints();
app.MapMusicImportFolderUploadEndpoints();
app.MapLibrarySyncEndpoints();
app.MapAudioCacheEndpoints();
app.MapSystemEndpoints();

// Health check endpoint
app.MapGet("/health", () => Results.Ok(new { status = "healthy", timestamp = DateTime.UtcNow }))
    .WithTags("Health");

app.MapGet("/health/ready", async (
    AudioFingerprintCapabilityState fingerprintCapability,
    LibraryRuntimeSettings activeLibrarySettings,
    DirectLibrarySyncService directLibrarySync,
    CancellationToken cancellationToken) =>
{
    if (activeLibrarySettings.IsDirectMode)
    {
        return await directLibrarySync.IsSourceOnlineAsync(cancellationToken)
            ? Results.Ok(new
            {
                status = "ready",
                libraryMode = "direct",
                fingerprintAvailable = fingerprintCapability.Current.IsAvailable,
                timestamp = DateTime.UtcNow
            })
            : Results.Json(new
            {
                status = "not-ready",
                libraryMode = "direct",
                errorCode = "DIRECT_LIBRARY_UNAVAILABLE",
                timestamp = DateTime.UtcNow
            }, statusCode: StatusCodes.Status503ServiceUnavailable);
    }

    return fingerprintCapability.Current.IsAvailable
        ? Results.Ok(new
        {
            status = "ready",
            libraryMode = "managed",
            fingerprintVersion = fingerprintCapability.Current.Version,
            fingerprintAlgorithm = fingerprintCapability.Current.Algorithm,
            timestamp = DateTime.UtcNow
        })
        : Results.Json(new
        {
            status = "not-ready",
            libraryMode = "managed",
            errorCode = fingerprintCapability.Current.ErrorCode,
            timestamp = DateTime.UtcNow
        }, statusCode: StatusCodes.Status503ServiceUnavailable);
})
    .WithTags("Health");

// API info endpoint
app.MapGet("/", () => Results.Ok(new 
{ 
    name = "Follow Music API", 
    version = "1.0.0",
    docs = "/swagger"
}));

// Auto-apply database migrations on startup
using (var scope = app.Services.CreateScope())
{
    var db = scope.ServiceProvider.GetRequiredService<FollowDbContext>();
    db.Database.Migrate();
    // Force active storage backend initialization before the API can report itself ready.
    _ = scope.ServiceProvider.GetRequiredService<IStorageService>();
    var adminInitializer = scope.ServiceProvider.GetRequiredService<AdminAccountInitializer>();
    await adminInitializer.InitializeAsync();
    // Before the cache starts, which would otherwise trim itself to the deployment's smaller limit.
    app.Services.GetRequiredService<AudioTranscodeCache>().SetMaxCacheBytes(
        (await AudioPrecacheWorker.LoadSettingsAsync(db, CancellationToken.None)).MaxCacheBytes);
}

app.Run();

static string GetRequiredConnectionString(IConfiguration configuration)
{
    var connectionString = configuration.GetConnectionString("DefaultConnection");
    return string.IsNullOrWhiteSpace(connectionString)
        ? throw new InvalidOperationException(
            "ConnectionStrings:DefaultConnection 必须通过安全配置提供")
        : connectionString;
}

static string GetRequiredJwtSecret(IConfiguration configuration)
{
    var secret = configuration["JwtSettings:SecretKey"];
    if (string.IsNullOrWhiteSpace(secret) || Encoding.UTF8.GetByteCount(secret) < 32)
    {
        throw new InvalidOperationException(
            "JwtSettings:SecretKey 必须通过安全配置提供且至少为 32 字节");
    }

    return secret;
}

public partial class Program;
