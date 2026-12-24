using System.Security.Cryptography;
using Follow.Core.Entities;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Follow.Shared.Errors;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Services;

public sealed class InvitationService : IInvitationService
{
    public const int DefaultExpiryHours = 48;
    public const int MinimumExpiryHours = 1;
    public const int MaximumExpiryHours = 168;

    private const int SecretSize = 32;
    private readonly FollowDbContext _context;

    public InvitationService(FollowDbContext context)
    {
        _context = context;
    }

    public async Task<InvitationIssueResponse> IssueAsync(
        Guid administratorId,
        InvitationIssueRequest request,
        CancellationToken cancellationToken = default)
    {
        var isAdministrator = await _context.Users.AsNoTracking().AnyAsync(
            user => user.Id == administratorId && user.Role == UserRole.Admin,
            cancellationToken);
        if (!isAdministrator)
        {
            throw Error(
                403,
                "invitation_forbidden",
                "只有管理员可以创建邀请");
        }

        var role = ParseRole(request.Role);
        var expiryHours = request.ExpiresInHours ?? DefaultExpiryHours;
        if (expiryHours is < MinimumExpiryHours or > MaximumExpiryHours)
        {
            throw Error(
                400,
                "invitation_expiry_invalid",
                $"邀请有效期必须为 {MinimumExpiryHours}-{MaximumExpiryHours} 小时");
        }

        var intendedEmail = string.IsNullOrWhiteSpace(request.IntendedEmail)
            ? null
            : UserCredentialPolicy.NormalizeEmail(request.IntendedEmail);
        var secret = RandomNumberGenerator.GetBytes(SecretSize);
        var token = EncodeBase64Url(secret);
        var invitation = new UserInvitation
        {
            TokenHash = SHA256.HashData(secret),
            Role = role,
            ExpiresAt = DateTime.UtcNow.AddHours(expiryHours),
            CreatedByUserId = administratorId,
            IntendedEmail = intendedEmail
        };
        _context.UserInvitations.Add(invitation);
        await _context.SaveChangesAsync(cancellationToken);

        return new InvitationIssueResponse(
            invitation.Id,
            token,
            invitation.Role.ToString(),
            invitation.IntendedEmail,
            invitation.ExpiresAt);
    }

    public async Task<InvitationInspectionDto> InspectAsync(
        string rawToken,
        CancellationToken cancellationToken = default)
    {
        var invitation = await GetAvailableAsync(rawToken, cancellationToken);
        return new InvitationInspectionDto(
            invitation.Id,
            invitation.Role.ToString(),
            invitation.IntendedEmail,
            invitation.ExpiresAt);
    }

    public async Task<UserInvitation> GetAvailableAsync(
        string rawToken,
        CancellationToken cancellationToken = default)
    {
        var hash = HashToken(rawToken);
        var invitation = await _context.UserInvitations.FirstOrDefaultAsync(
            candidate => candidate.TokenHash == hash,
            cancellationToken);
        return ValidateAvailability(invitation, DateTime.UtcNow);
    }

    public async Task MarkUsedAsync(
        UserInvitation invitation,
        DateTime usedAt,
        CancellationToken cancellationToken = default)
    {
        if (_context.Database.IsRelational())
        {
            var updated = await _context.UserInvitations
                .Where(candidate =>
                    candidate.Id == invitation.Id &&
                    candidate.Version == invitation.Version &&
                    candidate.UsedAt == null &&
                    candidate.RevokedAt == null &&
                    candidate.ExpiresAt > usedAt)
                .ExecuteUpdateAsync(setters => setters
                    .SetProperty(candidate => candidate.UsedAt, usedAt)
                    .SetProperty(candidate => candidate.UpdatedAt, usedAt)
                    .SetProperty(candidate => candidate.Version, candidate => candidate.Version + 1),
                    cancellationToken);
            if (updated == 1)
            {
                _context.Entry(invitation).State = EntityState.Detached;
                return;
            }

            var current = await _context.UserInvitations.AsNoTracking().FirstOrDefaultAsync(
                candidate => candidate.Id == invitation.Id,
                cancellationToken);
            _ = ValidateAvailability(current, usedAt);
            throw Error(
                409,
                "invitation_used",
                "邀请已被使用");
        }

        _ = ValidateAvailability(invitation, usedAt);
        invitation.UsedAt = usedAt;
        invitation.UpdatedAt = usedAt;
        invitation.Version++;
    }

    public async Task<IReadOnlyList<InvitationListItemDto>> ListAsync(
        int limit = 50,
        CancellationToken cancellationToken = default)
    {
        var bounded = Math.Clamp(limit, 1, 100);
        var now = DateTime.UtcNow;
        var rows = await _context.UserInvitations
            .AsNoTracking()
            .OrderByDescending(item => item.CreatedAt)
            .ThenByDescending(item => item.Id)
            .Take(bounded)
            .Select(item => new
            {
                item.Id,
                item.Role,
                item.IntendedEmail,
                item.CreatedAt,
                item.ExpiresAt,
                item.UsedAt,
                item.RevokedAt
            })
            .ToListAsync(cancellationToken);

        return rows
            .Select(item => new InvitationListItemDto(
                item.Id,
                item.Role.ToString(),
                item.IntendedEmail,
                item.RevokedAt != null
                    ? "revoked"
                    : item.UsedAt != null
                        ? "used"
                        : item.ExpiresAt <= now
                            ? "expired"
                            : "pending",
                item.CreatedAt,
                item.ExpiresAt,
                item.UsedAt,
                item.RevokedAt))
            .ToArray();
    }

    public async Task<bool> RevokeAsync(
        Guid invitationId,
        CancellationToken cancellationToken = default)
    {
        var now = DateTime.UtcNow;
        if (_context.Database.IsRelational())
        {
            var updated = await _context.UserInvitations
                .Where(item =>
                    item.Id == invitationId &&
                    item.UsedAt == null &&
                    item.RevokedAt == null)
                .ExecuteUpdateAsync(setters => setters
                    .SetProperty(item => item.RevokedAt, now)
                    .SetProperty(item => item.UpdatedAt, now)
                    .SetProperty(item => item.Version, item => item.Version + 1),
                    cancellationToken);
            if (updated == 1)
                return true;

            var existing = await _context.UserInvitations
                .AsNoTracking()
                .FirstOrDefaultAsync(item => item.Id == invitationId, cancellationToken);
            if (existing == null)
                return false;
            if (existing.UsedAt != null)
                throw Error(409, "invitation_used", "邀请已被使用，无法撤销");
            return true;
        }

        var invitation = await _context.UserInvitations
            .FirstOrDefaultAsync(item => item.Id == invitationId, cancellationToken);
        if (invitation == null)
            return false;
        if (invitation.UsedAt != null)
            throw Error(409, "invitation_used", "邀请已被使用，无法撤销");
        if (invitation.RevokedAt != null)
            return true;

        invitation.RevokedAt = now;
        invitation.UpdatedAt = now;
        invitation.Version++;
        await _context.SaveChangesAsync(cancellationToken);
        return true;
    }

    private static UserInvitation ValidateAvailability(UserInvitation? invitation, DateTime now)
    {
        if (invitation == null)
        {
            throw Error(
                400,
                "invitation_invalid",
                "邀请无效");
        }

        if (invitation.RevokedAt != null)
        {
            throw Error(
                409,
                "invitation_revoked",
                "邀请已撤销");
        }

        if (invitation.UsedAt != null)
        {
            throw Error(
                409,
                "invitation_used",
                "邀请已被使用");
        }

        if (invitation.ExpiresAt <= now)
        {
            throw Error(
                410,
                "invitation_expired",
                "邀请已过期");
        }

        return invitation;
    }

    private static byte[] HashToken(string rawToken)
    {
        if (string.IsNullOrWhiteSpace(rawToken) ||
            rawToken.Length != 43 ||
            rawToken.Any(character =>
                !char.IsAsciiLetterOrDigit(character) && character is not '-' and not '_'))
        {
            throw Error(
                400,
                "invitation_invalid",
                "邀请无效");
        }

        try
        {
            var encoded = rawToken.Replace('-', '+').Replace('_', '/');
            encoded = encoded.PadRight(encoded.Length + ((4 - encoded.Length % 4) % 4), '=');
            var secret = Convert.FromBase64String(encoded);
            if (secret.Length != SecretSize)
            {
                throw new FormatException();
            }

            return SHA256.HashData(secret);
        }
        catch (FormatException)
        {
            throw Error(
                400,
                "invitation_invalid",
                "邀请无效");
        }
    }

    private static UserRole ParseRole(string? value)
    {
        if (!string.IsNullOrWhiteSpace(value) &&
            !int.TryParse(value, out _) &&
            Enum.TryParse<UserRole>(value, true, out var role) &&
            Enum.IsDefined(role))
        {
            return role;
        }

        throw Error(
            400,
            "invitation_role_invalid",
            "邀请角色必须为 Member 或 Admin");
    }

    private static string EncodeBase64Url(byte[] secret) =>
        Convert.ToBase64String(secret)
            .TrimEnd('=')
            .Replace('+', '-')
            .Replace('/', '_');

    private static ApiContractException Error(int statusCode, string code, string message) =>
        new(statusCode, code, message);
}
