using Follow.Core.Entities;
using Follow.Shared.DTOs;

namespace Follow.Core.Interfaces;

public interface IInvitationService
{
    Task<InvitationIssueResponse> IssueAsync(
        Guid administratorId,
        InvitationIssueRequest request,
        CancellationToken cancellationToken = default);

    Task<InvitationInspectionDto> InspectAsync(
        string rawToken,
        CancellationToken cancellationToken = default);

    Task<UserInvitation> GetAvailableAsync(
        string rawToken,
        CancellationToken cancellationToken = default);

    Task MarkUsedAsync(
        UserInvitation invitation,
        DateTime usedAt,
        CancellationToken cancellationToken = default);

    Task<IReadOnlyList<InvitationListItemDto>> ListAsync(
        int limit = 50,
        CancellationToken cancellationToken = default);

    Task<bool> RevokeAsync(
        Guid invitationId,
        CancellationToken cancellationToken = default);
}
