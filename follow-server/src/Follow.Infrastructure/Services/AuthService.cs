using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Follow.Shared.Errors;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Microsoft.Extensions.Configuration;

namespace Follow.Infrastructure.Services;

public class AuthService : IAuthService
{
    /// <summary>
    /// How long a replaced refresh token still gets its successor, for a client whose refresh
    /// succeeded but whose reply was lost. Later use counts as theft and revokes the session.
    /// </summary>
    internal static readonly TimeSpan RefreshReplayWindow = TimeSpan.FromMinutes(5);

    private readonly FollowDbContext _context;
    private readonly IPasswordHasher _passwordHasher;
    private readonly IJwtService _jwtService;
    private readonly RefreshTokenProtector _refreshTokenProtector;
    private readonly IInvitationService _invitationService;
    private readonly int _refreshTokenExpirationDays;
    private readonly IConfiguration _configuration;

    public AuthService(
        FollowDbContext context,
        IPasswordHasher passwordHasher,
        IJwtService jwtService,
        RefreshTokenProtector refreshTokenProtector,
        IConfiguration configuration,
        IInvitationService invitationService)
    {
        _configuration = configuration;
        _context = context;
        _passwordHasher = passwordHasher;
        _jwtService = jwtService;
        _refreshTokenProtector = refreshTokenProtector;
        _invitationService = invitationService;
        _refreshTokenExpirationDays = int.Parse(
            configuration.GetSection("JwtSettings")["RefreshTokenExpirationDays"] ?? "7");
    }

    // Precomputed dummy PBKDF2 hash used when login identifier does not match any account
    // to keep response timing consistent and reduce account enumeration side channels.
    private static readonly string DummyPasswordHash = new PasswordHasher().HashPassword("follow-dummy-timing-guard");

    public async Task<AuthResponse> AcceptInvitationAsync(
        InvitationAcceptRequest request,
        string? userAgent = null,
        string? ipAddress = null,
        CancellationToken cancellationToken = default)
    {
        NormalizedUserCredentials credentials;
        try
        {
            credentials = UserCredentialPolicy.NormalizeAndValidate(
                request.Username,
                request.Email,
                request.Password);
        }
        catch (Exception ex) when (ex is ArgumentException or DomainValidationException)
        {
            throw new ApiContractException(
                400,
                "account_details_invalid",
                "用户名、邮箱或密码不符合要求");
        }

        await using var transaction = _context.Database.IsRelational()
            ? await _context.Database.BeginTransactionAsync(cancellationToken)
            : null;

        try
        {
            var invitation = await _invitationService.GetAvailableAsync(
                request.Token,
                cancellationToken);
            if (invitation.IntendedEmail != null &&
                !string.Equals(
                    invitation.IntendedEmail,
                    credentials.Email,
                    StringComparison.Ordinal))
            {
                throw new ApiContractException(
                    400,
                    "invitation_email_mismatch",
                    "邮箱与邀请不匹配");
            }

            if (await _context.Users.AnyAsync(
                    user => user.Email == credentials.Email || user.Username == credentials.Username,
                    cancellationToken))
            {
                throw IdentityConflict();
            }

            var now = DateTime.UtcNow;
            await _invitationService.MarkUsedAsync(invitation, now, cancellationToken);
            var user = new User
            {
                Username = credentials.Username,
                Email = credentials.Email,
                PasswordHash = _passwordHasher.HashPassword(credentials.Password),
                Role = invitation.Role
            };
            _context.Users.Add(user);
            var (session, refreshToken) = AddSession(
                user,
                "body",
                request.DeviceName,
                userAgent,
                ipAddress);
            await _context.SaveChangesAsync(cancellationToken);
            if (transaction != null)
            {
                await transaction.CommitAsync(cancellationToken);
            }

            return CreateAuthResponse(user, session, refreshToken);
        }
        catch (DbUpdateException exception) when (exception.InnerException is Npgsql.PostgresException { SqlState: Npgsql.PostgresErrorCodes.UniqueViolation })
        {
            if (transaction != null)
            {
                await transaction.RollbackAsync(cancellationToken);
            }

            throw IdentityConflict(exception);
        }
        catch
        {
            if (transaction != null)
            {
                await transaction.RollbackAsync(cancellationToken);
            }

            throw;
        }
    }

    public async Task<AuthResponse> LoginAsync(LoginRequest request, string? userAgent = null, string? ipAddress = null)
    {
        var normalizedIdentifier = UserCredentialPolicy.NormalizeLoginIdentifier(request.Identifier);
        if (normalizedIdentifier.Length == 0)
            throw new DomainValidationException("请输入用户名或邮箱");

        var user = await _context.Users.FirstOrDefaultAsync(u =>
            u.Username == normalizedIdentifier || u.Email == normalizedIdentifier);

        if (user == null)
        {
            _passwordHasher.VerifyPassword(request.Password ?? string.Empty, DummyPasswordHash);
            throw new DomainUnauthorizedException("用户名/邮箱或密码错误");
        }

        if (!_passwordHasher.VerifyPassword(request.Password ?? string.Empty, user.PasswordHash))
            throw new DomainUnauthorizedException("用户名/邮箱或密码错误");

        await using var transaction = await LockCredentialsAsync(user);
        var response = await CreateSessionAsync(user, request.TokenTransport, request.DeviceName, userAgent, ipAddress);
        if (transaction != null) await transaction.CommitAsync();
        return response;
    }

    public async Task ChangePasswordAsync(Guid userId, Guid sessionId, ChangePasswordRequest request)
    {
        var user = await _context.Users.FindAsync(userId)
            ?? throw new DomainUnauthorizedException("用户不存在");
        if (string.IsNullOrEmpty(request.CurrentPassword) ||
            !_passwordHasher.VerifyPassword(request.CurrentPassword, user.PasswordHash))
            throw new DomainValidationException("当前密码错误");

        var admin = _configuration.GetSection(AdminAccountOptions.SectionName);
        var adminUsername = UserCredentialPolicy.NormalizeLoginIdentifier(admin["Username"] ?? "");
        var adminEmail = UserCredentialPolicy.NormalizeLoginIdentifier(admin["Email"] ?? "");
        if (user.Role == UserRole.Admin && (user.Username == adminUsername || user.Email == adminEmail))
            throw new DomainValidationException("环境管理员的密码由服务器配置管理，请更新配置后重启服务");

        await UpdatePasswordAsync(user, request.NewPassword, sessionId, "password-changed");
    }

    public async Task<bool> ResetMemberPasswordAsync(Guid userId, string password)
    {
        var user = await _context.Users.FindAsync(userId);
        if (user is null) return false;
        if (user.Role != UserRole.Member)
            throw new DomainValidationException("此操作仅支持普通成员。环境管理员的密码由服务器配置管理");

        await UpdatePasswordAsync(user, password, null, "password-reset");
        return true;
    }

    private async Task UpdatePasswordAsync(User user, string password, Guid? retainedSession, string reason)
    {
        UserCredentialPolicy.ValidatePassword(password);
        var passwordHash = _passwordHasher.HashPassword(password);
        await using var transaction = await LockCredentialsAsync(user);
        user.PasswordHash = passwordHash;
        var sessions = await _context.UserSessions
            .Where(session => session.UserId == user.Id && session.RevokedAt == null &&
                              session.Id != retainedSession)
            .ToListAsync();
        var now = DateTime.UtcNow;
        foreach (var session in sessions)
        {
            session.RevokedAt = now;
            session.RevokedReason = reason;
            session.Version++;
        }

        try
        {
            await _context.SaveChangesAsync();
            if (transaction != null) await transaction.CommitAsync();
        }
        catch (DbUpdateConcurrencyException exception)
        {
            throw new DomainConflictException("账号或会话状态已变更，请重试", exception);
        }
    }

    private async Task<IDbContextTransaction?> LockCredentialsAsync(User user)
    {
        if (!_context.Database.IsRelational()) return null;

        var transaction = await _context.Database.BeginTransactionAsync();
        try
        {
            // Serialize session creation and password updates for the same
            // account, and reject credentials read before a concurrent change.
            var matched = await _context.Users
                .Where(candidate => candidate.Id == user.Id &&
                                    candidate.PasswordHash == user.PasswordHash &&
                                    candidate.Role == user.Role)
                .ExecuteUpdateAsync(setters =>
                    setters.SetProperty(candidate => candidate.PasswordHash, candidate => candidate.PasswordHash));
            if (matched != 1)
                throw new DomainConflictException("账号状态已变更，请重试");
            return transaction;
        }
        catch
        {
            await transaction.DisposeAsync();
            throw;
        }
    }

    public async Task<AuthResponse> RefreshTokenAsync(RefreshTokenRequest request, string? ipAddress = null)
    {
        if (!_refreshTokenProtector.TryRead(request.RefreshToken, out var sessionId, out var presentedHash))
            throw new DomainUnauthorizedException("无效或过期的刷新令牌");

        var session = await _context.UserSessions
            .Include(item => item.User)
            .FirstOrDefaultAsync(item => item.Id == sessionId);

        if (session == null || session.RevokedAt != null || session.ExpiresAt <= DateTime.UtcNow)
            throw new DomainUnauthorizedException("无效或过期的刷新令牌");

        var issued = _refreshTokenProtector.IssueSuccessor(request.RefreshToken);
        if (!RefreshTokenProtector.Matches(session.RefreshTokenHash, presentedHash))
        {
            if (session.PreviousRefreshTokenHash != null &&
                RefreshTokenProtector.Matches(session.PreviousRefreshTokenHash, presentedHash))
            {
                if (session.RotatedAt > DateTime.UtcNow - RefreshReplayWindow &&
                    RefreshTokenProtector.Matches(session.RefreshTokenHash, issued.Hash))
                {
                    return CreateAuthResponse(session.User, session, issued.Token);
                }

                session.RevokedAt = DateTime.UtcNow;
                session.RevokedReason = "refresh-token-reuse";
                session.Version++;
                try
                {
                    await _context.SaveChangesAsync();
                }
                catch (DbUpdateConcurrencyException exception)
                {
                    throw new DomainConflictException("会话状态已变更", exception);
                }

                throw new DomainUnauthorizedException("检测到刷新令牌重放，会话已撤销");
            }

            throw new DomainUnauthorizedException("无效或过期的刷新令牌");
        }

        var now = DateTime.UtcNow;
        session.PreviousRefreshTokenHash = session.RefreshTokenHash;
        session.RefreshTokenHash = issued.Hash;
        session.LastUsedAt = now;
        session.RotatedAt = now;
        session.ExpiresAt = now.AddDays(_refreshTokenExpirationDays);
        if (!string.IsNullOrWhiteSpace(ipAddress))
            session.IpAddress = NormalizeTruncated(ipAddress, 64);
        session.Version++;
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException exception)
        {
            throw new DomainConflictException("刷新令牌已轮换", exception);
        }

        return CreateAuthResponse(session.User, session, issued.Token);
    }

    public async Task DeleteAccountAsync(
        Guid userId,
        Guid sessionId,
        DeleteAccountRequest request,
        CancellationToken cancellationToken = default)
    {
        await using var transaction = _context.Database.IsRelational()
            ? await _context.Database.BeginTransactionAsync(cancellationToken)
            : null;

        try
        {
            if (transaction != null)
            {
                await AdminRoleInvariantLock.AcquireAsync(_context, cancellationToken);
            }

            var user = await _context.Users
                .Include(candidate => candidate.Sessions)
                .SingleOrDefaultAsync(candidate => candidate.Id == userId, cancellationToken);
            var now = DateTime.UtcNow;
            var activeSession = user?.Sessions.Any(session =>
                session.Id == sessionId &&
                session.RevokedAt == null &&
                session.ExpiresAt > now) == true;
            if (user == null || !activeSession)
            {
                throw new ApiContractException(
                    401,
                    "account_unauthorized",
                    "无法验证当前账号会话");
            }

            if (string.IsNullOrEmpty(request.Password) ||
                !_passwordHasher.VerifyPassword(request.Password, user.PasswordHash))
            {
                throw new ApiContractException(
                    401,
                    "current_password_invalid",
                    "当前密码不正确");
            }

            if (user.Role == UserRole.Admin)
            {
                if (IsEnvironmentAdmin(user))
                {
                    throw new ApiContractException(
                        409,
                        "environment_admin",
                        "不能删除部署环境配置的管理员账号");
                }

                var administratorCount = await _context.Users.CountAsync(
                    candidate => candidate.Role == UserRole.Admin,
                    cancellationToken);
                if (administratorCount <= 1)
                {
                    throw new ApiContractException(
                        409,
                        "last_admin",
                        "必须至少保留一个管理员账号");
                }
            }

            // Deleting the user cascades to all sessions atomically within the transaction;
            // avoid mutating session concurrency tokens right before cascade delete.
            _context.Users.Remove(user);
            await _context.SaveChangesAsync(cancellationToken);
            if (transaction != null)
            {
                await transaction.CommitAsync(cancellationToken);
            }
        }
        catch
        {
            if (transaction != null)
            {
                await transaction.RollbackAsync(cancellationToken);
            }

            throw;
        }
    }

    public async Task<bool> LogoutAsync(Guid userId, Guid sessionId) =>
        await RevokeSessionAsync(userId, sessionId);

    public async Task LogoutAllAsync(Guid userId)
    {
        var now = DateTime.UtcNow;
        if (_context.Database.IsRelational())
        {
            await _context.UserSessions
                .Where(session => session.UserId == userId && session.RevokedAt == null)
                .ExecuteUpdateAsync(setters => setters
                    .SetProperty(session => session.RevokedAt, now)
                    .SetProperty(session => session.RevokedReason, "logout-all")
                    .SetProperty(session => session.UpdatedAt, now)
                    .SetProperty(session => session.Version, session => session.Version + 1));
            return;
        }

        for (var attempt = 0; attempt < 3; attempt++)
        {
            var sessions = await _context.UserSessions
                .Where(session => session.UserId == userId && session.RevokedAt == null)
                .ToListAsync();
            if (sessions.Count == 0) return;

            foreach (var session in sessions)
            {
                session.RevokedAt = now;
                session.RevokedReason = "logout-all";
                session.Version++;
            }

            try
            {
                await _context.SaveChangesAsync();
                return;
            }
            catch (DbUpdateConcurrencyException) when (attempt < 2)
            {
                DetachTrackedSessions();
            }
        }
    }

    public async Task<List<SessionDto>> GetSessionsAsync(Guid userId, Guid currentSessionId)
    {
        return await _context.UserSessions
            .AsNoTracking()
            .Where(session => session.UserId == userId &&
                              session.RevokedAt == null &&
                              session.ExpiresAt > DateTime.UtcNow)
            .OrderByDescending(session => session.LastUsedAt)
            .ThenBy(session => session.Id)
            .Select(session => new SessionDto(
                session.Id,
                session.DeviceName,
                session.ClientType,
                session.CreatedAt,
                session.LastUsedAt,
                session.ExpiresAt,
                session.Id == currentSessionId,
                session.IpAddress))
            .ToListAsync();
    }

    public async Task<bool> RevokeSessionAsync(Guid userId, Guid sessionId)
    {
        var now = DateTime.UtcNow;
        if (_context.Database.IsRelational())
        {
            var updated = await _context.UserSessions
                .Where(session => session.Id == sessionId &&
                                  session.UserId == userId &&
                                  session.RevokedAt == null)
                .ExecuteUpdateAsync(setters => setters
                    .SetProperty(session => session.RevokedAt, now)
                    .SetProperty(session => session.RevokedReason, "logout")
                    .SetProperty(session => session.UpdatedAt, now)
                    .SetProperty(session => session.Version, session => session.Version + 1));
            return updated > 0 || await _context.UserSessions.AsNoTracking().AnyAsync(session =>
                session.Id == sessionId && session.UserId == userId);
        }

        for (var attempt = 0; attempt < 3; attempt++)
        {
            var session = await _context.UserSessions.FirstOrDefaultAsync(item =>
                item.Id == sessionId && item.UserId == userId);
            if (session == null) return false;
            if (session.RevokedAt != null) return true;

            session.RevokedAt = now;
            session.RevokedReason = "logout";
            session.Version++;
            try
            {
                await _context.SaveChangesAsync();
                return true;
            }
            catch (DbUpdateConcurrencyException) when (attempt < 2)
            {
                DetachTrackedSessions();
            }
        }

        throw new DomainConflictException("会话状态持续冲突，请重试");
    }

    public Task<bool> IsSessionActiveAsync(Guid userId, Guid sessionId) =>
        _context.UserSessions.AsNoTracking().AnyAsync(session =>
            session.Id == sessionId &&
            session.UserId == userId &&
            session.RevokedAt == null &&
            session.ExpiresAt > DateTime.UtcNow);

    public Task<User?> GetUserByIdAsync(Guid userId) =>
        _context.Users.FindAsync(userId).AsTask();

    private async Task<AuthResponse> CreateSessionAsync(
        User user,
        string tokenTransport,
        string? deviceName,
        string? userAgent,
        string? ipAddress)
    {
        var (session, refreshToken) = AddSession(user, tokenTransport, deviceName, userAgent, ipAddress);
        await _context.SaveChangesAsync();
        return CreateAuthResponse(user, session, refreshToken);
    }

    private (UserSession Session, string RefreshToken) AddSession(
        User user,
        string tokenTransport,
        string? deviceName,
        string? userAgent,
        string? ipAddress)
    {
        var clientType = NormalizeTransport(tokenTransport);
        var now = DateTime.UtcNow;
        var session = new UserSession
        {
            User = user,
            UserId = user.Id,
            RefreshTokenHash = [],
            LastUsedAt = now,
            ExpiresAt = now.AddDays(_refreshTokenExpirationDays),
            DeviceName = NormalizeOptional(deviceName, 64),
            ClientType = clientType,
            UserAgent = NormalizeTruncated(userAgent, 256),
            IpAddress = NormalizeTruncated(ipAddress, 64)
        };
        var issued = _refreshTokenProtector.Issue(session.Id);
        session.RefreshTokenHash = issued.Hash;
        _context.UserSessions.Add(session);
        return (session, issued.Token);
    }

    private AuthResponse CreateAuthResponse(User user, UserSession session, string refreshToken)
    {
        var accessToken = _jwtService.GenerateAccessToken(user, session.Id);
        var userDto = new UserDto(
            user.Id,
            user.Username,
            user.Email,
            user.Role.ToString(),
            user.AvatarUrl,
            user.CreatedAt);

        return new AuthResponse(
            accessToken,
            refreshToken,
            session.Id,
            session.ExpiresAt,
            userDto);
    }

    private static string NormalizeTransport(string? transport)
    {
        var normalized = transport?.Trim().ToLowerInvariant() ?? "body";
        return normalized is "body" or "cookie"
            ? normalized
            : throw new DomainValidationException("tokenTransport 必须是 body 或 cookie");
    }

    private static string? NormalizeOptional(string? value, int maxLength)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var normalized = value.Trim();
        if (normalized.Length > maxLength)
            throw new DomainValidationException($"值不能超过 {maxLength} 个字符");
        return normalized;
    }

    private static string? NormalizeTruncated(string? value, int maxLength)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var normalized = value.Trim();
        return normalized.Length <= maxLength ? normalized : normalized[..maxLength];
    }

    private bool IsEnvironmentAdmin(User user)
    {
        var admin = _configuration.GetSection(AdminAccountOptions.SectionName);
        var adminUsername = UserCredentialPolicy.NormalizeLoginIdentifier(admin["Username"] ?? "");
        var adminEmail = UserCredentialPolicy.NormalizeLoginIdentifier(admin["Email"] ?? "");
        return (!string.IsNullOrEmpty(adminUsername) && user.Username == adminUsername) ||
               (!string.IsNullOrEmpty(adminEmail) && user.Email == adminEmail);
    }

    private static ApiContractException IdentityConflict(Exception? innerException = null)
    {
        var exception = new ApiContractException(
            409,
            "identity_conflict",
            "用户名或邮箱已被使用");
        if (innerException != null)
        {
            exception.Data[nameof(innerException)] = innerException.GetType().Name;
        }

        return exception;
    }

    private void DetachTrackedSessions()
    {
        foreach (var entry in _context.ChangeTracker.Entries<UserSession>())
            entry.State = EntityState.Detached;
    }
}
