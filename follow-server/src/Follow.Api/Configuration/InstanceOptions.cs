using System.Text.RegularExpressions;

namespace Follow.Api.Configuration;

public sealed class InstanceOptions
{
    public const string SectionName = "Instance";

    private static readonly Regex SemanticVersionPattern = new(
        "^[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?$",
        RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

    public string InstanceId { get; set; } = string.Empty;
    public string InstanceName { get; set; } = string.Empty;
    public int ProtocolVersion { get; set; }
    public string MinimumClientVersion { get; set; } = string.Empty;
    public string ApiBasePath { get; set; } = string.Empty;
    public InstanceCapabilitiesOptions Capabilities { get; set; } = new();
    public string PrivacyPolicyUrl { get; set; } = string.Empty;
    public string TermsUrl { get; set; } = string.Empty;
    public string SupportUrl { get; set; } = string.Empty;

    public InstanceRuntimeSettings ToRuntimeSettings(string environmentName)
    {
        if (!Guid.TryParse(InstanceId, out var instanceId) || instanceId == Guid.Empty)
            throw Invalid(nameof(InstanceId), "must be a non-empty GUID persisted by the operator");

        var instanceName = InstanceName.Trim();
        if (instanceName.Length is < 1 or > 80 || instanceName.Any(char.IsControl))
            throw Invalid(nameof(InstanceName), "must contain 1 to 80 display characters");

        if (ProtocolVersion < 1)
            throw Invalid(nameof(ProtocolVersion), "must be positive");

        var minimumClientVersion = MinimumClientVersion.Trim();
        if (!SemanticVersionPattern.IsMatch(minimumClientVersion))
            throw Invalid(nameof(MinimumClientVersion), "must be a semantic version such as 0.1.0");

        var apiBasePath = ValidateApiBasePath(ApiBasePath);
        var capabilities = ValidateCapabilities(Capabilities);
        var allowLoopbackHttp = string.Equals(
            environmentName,
            "Development",
            StringComparison.OrdinalIgnoreCase);

        return new InstanceRuntimeSettings(
            instanceId,
            instanceName,
            ProtocolVersion,
            minimumClientVersion,
            apiBasePath,
            capabilities,
            ValidatePublicUrl(nameof(PrivacyPolicyUrl), PrivacyPolicyUrl, allowLoopbackHttp),
            ValidatePublicUrl(nameof(TermsUrl), TermsUrl, allowLoopbackHttp),
            ValidatePublicUrl(nameof(SupportUrl), SupportUrl, allowLoopbackHttp));
    }

    private static string ValidateApiBasePath(string value)
    {
        var path = value.Trim();
        if (path.Length is < 2 or > 128 ||
            !path.StartsWith('/') ||
            path.StartsWith("//", StringComparison.Ordinal) ||
            path.EndsWith('/') ||
            path.Contains('\\') ||
            path.Contains('?') ||
            path.Contains('#') ||
            path.Any(character => char.IsWhiteSpace(character) || char.IsControl(character)))
        {
            throw Invalid(nameof(ApiBasePath), "must be a normalized relative path such as /api");
        }

        string decoded;
        try
        {
            decoded = Uri.UnescapeDataString(path);
        }
        catch (UriFormatException)
        {
            throw Invalid(nameof(ApiBasePath), "contains invalid escaping");
        }

        if (decoded.Split('/', StringSplitOptions.RemoveEmptyEntries)
            .Any(segment => segment is "." or ".."))
        {
            throw Invalid(nameof(ApiBasePath), "must not contain traversal segments");
        }

        return path;
    }

    private static InstanceCapabilitiesRuntimeSettings ValidateCapabilities(
        InstanceCapabilitiesOptions? capabilities)
    {
        if (capabilities?.Invitations is not bool invitations ||
            capabilities.AccountDeletion is not bool accountDeletion ||
            capabilities.RangeStreaming is not bool rangeStreaming ||
            capabilities.Lyrics is not bool lyrics ||
            capabilities.OfflineDownloads is not bool offlineDownloads)
        {
            throw Invalid(nameof(Capabilities), "must explicitly declare every supported capability");
        }

        return new InstanceCapabilitiesRuntimeSettings(
            invitations,
            accountDeletion,
            rangeStreaming,
            lyrics,
            offlineDownloads);
    }

    private static Uri ValidatePublicUrl(string propertyName, string value, bool allowLoopbackHttp)
    {
        var raw = value.Trim();
        if (raw.Any(character => char.IsWhiteSpace(character) || char.IsControl(character)) ||
            !Uri.TryCreate(raw, UriKind.Absolute, out var uri) ||
            string.IsNullOrWhiteSpace(uri.Host) ||
            !string.IsNullOrEmpty(uri.UserInfo) ||
            !string.IsNullOrEmpty(uri.Query) ||
            !string.IsNullOrEmpty(uri.Fragment))
        {
            throw Invalid(propertyName, "must be an absolute public URL without credentials, query, or fragment");
        }

        var trustedHttps = string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase);
        var localDevelopment = allowLoopbackHttp &&
            string.Equals(uri.Scheme, Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) &&
            uri.IsLoopback;
        if (!trustedHttps && !localDevelopment)
            throw Invalid(propertyName, "must use HTTPS outside loopback development");

        return uri;
    }

    private static InvalidOperationException Invalid(string propertyName, string message) =>
        new($"{SectionName}:{propertyName} {message}.");
}

public sealed class InstanceCapabilitiesOptions
{
    public bool? Invitations { get; set; }
    public bool? AccountDeletion { get; set; }
    public bool? RangeStreaming { get; set; }
    public bool? Lyrics { get; set; }
    public bool? OfflineDownloads { get; set; }
}

public sealed record InstanceCapabilitiesRuntimeSettings(
    bool Invitations,
    bool AccountDeletion,
    bool RangeStreaming,
    bool Lyrics,
    bool OfflineDownloads);

public sealed record InstanceRuntimeSettings(
    Guid InstanceId,
    string InstanceName,
    int ProtocolVersion,
    string MinimumClientVersion,
    string ApiBasePath,
    InstanceCapabilitiesRuntimeSettings Capabilities,
    Uri PrivacyPolicyUrl,
    Uri TermsUrl,
    Uri SupportUrl);
