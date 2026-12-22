namespace Follow.Shared.DTOs;

public sealed record ServerDiscoveryCapabilitiesDto(
    bool Invitations,
    bool AccountDeletion,
    bool RangeStreaming,
    bool Lyrics,
    bool OfflineDownloads);

public sealed record ServerDiscoveryDto(
    Guid InstanceId,
    string InstanceName,
    int ProtocolVersion,
    string MinimumClientVersion,
    string ApiBasePath,
    ServerDiscoveryCapabilitiesDto Capabilities,
    string PrivacyPolicyUrl,
    string TermsUrl,
    string SupportUrl);
