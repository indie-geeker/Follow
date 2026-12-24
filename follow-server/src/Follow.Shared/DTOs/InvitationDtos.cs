namespace Follow.Shared.DTOs;

public sealed record InvitationIssueRequest(
    string? IntendedEmail = null,
    string Role = "Member",
    int? ExpiresInHours = null);

public sealed record InvitationIssueResponse(
    Guid Id,
    string Token,
    string Role,
    string? IntendedEmail,
    DateTime ExpiresAt);

public sealed record InvitationInspectRequest(string Token);

public sealed record InvitationInspectionDto(
    Guid Id,
    string Role,
    string? IntendedEmail,
    DateTime ExpiresAt);

public sealed record InvitationAcceptRequest(
    string Token,
    string Username,
    string Email,
    string Password,
    string? DeviceName = null);

public sealed record InvitationListItemDto(
    Guid Id,
    string Role,
    string? IntendedEmail,
    string Status,
    DateTime CreatedAt,
    DateTime ExpiresAt,
    DateTime? UsedAt,
    DateTime? RevokedAt);
